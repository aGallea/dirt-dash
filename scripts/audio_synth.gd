extends Node
## Game audio (autoload "Sfx").
##
## Every sound is a clip on a plain AudioStreamPlayer, so web builds play them
## as browser samples (Web Audio). Mixing in Godot on the game thread
## ("Stream" playback) crackled on phones whenever a frame ran late, and
## samples can't use bus effects or live generators, so there are none:
##  * one engine per voiced car: a recorded engine loop (pre-filtered to drop
##    its fizz) whose pitch follows a small gearbox and whose volume follows
##    the throttle
##  * a tyre skid loop that follows how much the cars slide
##  * impacts for bumps and crashes, louder for harder hits
##  * synthesized one-shots (countdown beeps, lap chime, finish fanfare, nitro
##    whoosh), rendered once into clips with a light echo
##
## Continuous parameters are smoothed every frame, so gear changes and frame
## hiccups never jump.

signal impact_played
signal oneshot_played(kind: String, player: AudioStreamPlayer)

const MIX_RATE := 22050.0
const MAX_ENGINES := 4
const ENGINE_LOOP := preload("res://assets/audio/engine.ogg")
const SKID_LOOP := preload("res://assets/audio/skid.ogg")
const IMPACT := preload("res://assets/audio/impact.ogg")
## Engine loudness for your car; computer cars are ENGINE_CPU of that.
const ENGINE_DB := -7.0
const ENGINE_CPU := 0.3
## One-shot clips: level, and a computer car's nitro whoosh relative to yours.
const ONESHOT_DB := -6.0
const CPU_WHOOSH_DB := -11.0
const ONESHOT_VOICES := 6
const SKID_DB := -9.0
const IMPACT_DB := -3.0
## Hits closer together than this fold into one impact (scrapes report every frame).
const IMPACT_FOLD_MS := 70

## Upper edge (in speed01) of each gear; above the last one the engine just revs.
const GEAR_TOPS: Array[float] = [0.2, 0.42, 0.68, 1.0]
const GEAR_DOWN_HYST := 0.05
## Per-car timbre so four identical engines don't phase into one drone.
const CAR_PITCH: Array[float] = [1.0, 1.06, 0.93, 1.12]

const ECHO_LEN := 2646           # 0.12 s at MIX_RATE
const ECHO_FEEDBACK := 0.32
const ECHO_SEND := 0.35

var muted: bool = false
var master_volume: float = 0.8

## Offline render (see main.gd --audio-render): mix into `capture` instead of
## the generator, advancing by real frame time.
var capturing := false
var capture := PackedVector2Array()
var _cap_frac := 0.0

var _shots: Array[AudioStreamPlayer] = []
var _next_shot := 0
var _clips := {}   # key -> AudioStreamWAV, rendered on first use

# Engine targets (written by set_engine) and per-sample state, one slot per car.
var _gear := PackedInt32Array()
var _t_pitch := PackedFloat32Array()
var _t_vol := PackedFloat32Array()
var _pitch := PackedFloat32Array()
var _vol := PackedFloat32Array()
var _engines: Array[AudioStreamPlayer] = []

var _skid: AudioStreamPlayer
var _skid_level: float = 0.0
var _skid_target: float = 0.0
var _impact: AudioStreamPlayer
var _impact_ms: int = -100000
var _impact_strength: float = 0.0

var _voices: Array = []          # each: {kind, t, dur, freq, amp, phase, lp, pan}
var _echo := PackedVector2Array()
var _echo_pos: int = 0
var _echo_lp := Vector2.ZERO
var _lim_gain: float = 1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_make_recorded_players()
	for i in ONESHOT_VOICES:
		var p := AudioStreamPlayer.new()
		p.name = "Shot%d" % i
		add_child(p)
		_shots.append(p)


func _make_recorded_players() -> void:
	var loop := ENGINE_LOOP.duplicate() as AudioStreamOggVorbis
	loop.loop = true
	var length := loop.get_length()
	for i in MAX_ENGINES:
		var p := AudioStreamPlayer.new()
		p.name = "Engine%d" % i
		p.stream = loop
		p.volume_db = -80.0
		add_child(p)
		# Start each car at a different point in the loop so they never phase together.
		p.play(length * float(i) / MAX_ENGINES)
		_engines.append(p)
	var skid := SKID_LOOP.duplicate() as AudioStreamOggVorbis
	skid.loop = true
	_skid = AudioStreamPlayer.new()
	_skid.name = "Skid"
	_skid.stream = skid
	_skid.volume_db = -80.0
	add_child(_skid)
	_skid.play()
	_impact = AudioStreamPlayer.new()
	_impact.name = "Impact"
	_impact.stream = IMPACT
	_impact.max_polyphony = 4
	add_child(_impact)


## Packed arrays are values in GDScript, so each one is sized by name.
func _init() -> void:
	_t_pitch = _filled(1.0)
	_pitch = _filled(1.0)
	_t_vol = _filled(0.0)
	_vol = _filled(0.0)
	_gear.resize(MAX_ENGINES)
	_gear.fill(0)
	_echo.resize(ECHO_LEN)
	_echo.fill(Vector2.ZERO)


func _filled(value: float) -> PackedFloat32Array:
	var a := PackedFloat32Array()
	a.resize(MAX_ENGINES)
	a.fill(value)
	return a


func _notification(what: int) -> void:
	# Stop + drop the playback before the engine tears the audio server down,
	# otherwise the generator playback is reported as leaked on quit.
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_PREDELETE:
		shutdown()


func shutdown() -> void:
	for p in _shots:
		p.stop()
	for p in _engines:
		p.stop()
	if _skid:
		_skid.stop()
	if _impact:
		_impact.stop()


# --------------------------------------------------------------------------
# Public API
# --------------------------------------------------------------------------

func toggle_mute() -> void:
	set_muted(not muted)


func set_muted(m: bool) -> void:
	muted = m
	AudioServer.set_bus_mute(0, muted)


## speed01: 0..~1.4 of top speed. throttle: -1..1 raw input (revs even while
## the car is held at the start line). loud: player cars are louder.
## airborne: wheels spin free, so revs rise. pan: kept for callers; browser
## samples can't be panned reliably, so it is ignored.
func set_engine(index: int, speed01: float, boosting: bool, loud: bool, throttle: float,
		airborne: bool = false, pan: float = 0.0) -> void:
	if index < 0 or index >= MAX_ENGINES:
		return
	var s := maxf(speed01, 0.0)
	var thr := clampf(throttle, 0.0, 1.0)
	# Gearbox with hysteresis: shift up past a gear's top, down a bit below its bottom.
	var g: int = _gear[index]
	while g < GEAR_TOPS.size() - 1 and s > GEAR_TOPS[g]:
		g += 1
	while g > 0 and s < GEAR_TOPS[g - 1] - GEAR_DOWN_HYST:
		g -= 1
	_gear[index] = g
	var lo: float = 0.0 if g == 0 else GEAR_TOPS[g - 1] - GEAR_DOWN_HYST
	var hi: float = GEAR_TOPS[g]
	var rpm := 0.12 + 0.88 * clampf((s - lo) / (hi - lo), 0.0, 1.25)
	if g == 0:
		rpm = maxf(rpm, thr * 0.55)          # blip the throttle at standstill
	if airborne:
		rpm += 0.25 * thr + 0.1
	if boosting:
		rpm += 0.18
	_t_pitch[index] = (0.7 + rpm) * CAR_PITCH[index]
	var ld := minf(thr * (0.7 if airborne else 1.0) + (0.2 if boosting else 0.0), 1.0)
	# The gas is heard as loudness (and revs): no filter on browser samples.
	_t_vol[index] = (1.0 if loud else ENGINE_CPU) * (0.5 + 0.2 * clampf(s, 0.0, 1.0) + 0.3 * ld)


func silence_engines() -> void:
	_t_vol.fill(0.0)
	_skid_target = 0.0


## How much the cars are sliding, 0..1: drives the skid loop.
func set_hiss(level: float) -> void:
	_skid_target = clampf(level, 0.0, 1.0)


func beep(freq: float = 440.0, dur: float = 0.18) -> void:
	_shot("beep:%d:%.2f" % [int(freq), dur], [["beep", dur, freq, 0.2, 0.0]])


func lap_chime() -> void:
	_shot("chime", [["chime", 0.6, 660.0, 0.2, 0.0]])


func finish_fanfare() -> void:
	_shot("fanfare", [["chime", 0.6, 523.0, 0.18, 0.0], ["chime", 0.9, 784.0, 0.16, 0.18]])


func thud(strength: float = 1.0) -> void:
	var st := clampf(strength, 0.0, 1.0)
	var now := Time.get_ticks_msec()
	if now - _impact_ms < IMPACT_FOLD_MS:
		# Same crash, still ringing: only let a harder hit make it louder.
		if st > _impact_strength:
			_impact_strength = st
			_impact.volume_db = _impact_db(st)
		return
	_impact_ms = now
	_impact_strength = st
	_impact.volume_db = _impact_db(st)
	_impact.pitch_scale = randf_range(0.92, 1.08) - 0.1 * st   # harder = deeper
	_impact.play()
	impact_played.emit()


func _impact_db(st: float) -> float:
	return IMPACT_DB + linear_to_db(0.35 + 0.65 * st)


## Nitro whoosh: full for your car, quiet for computer cars (they boost
## together just after GO, and stacked full-volume noise drowned the race).
func whoosh(loud: bool = true) -> void:
	_shot("whoosh", [["whoosh", 0.6, 0.0, 0.25, 0.0]], 0.0 if loud else CPU_WHOOSH_DB)


## Item crate opened / nitro refilled: a quick rising two-note chime.
func item_pickup() -> void:
	_shot("pickup", [["chime", 0.25, 880.0, 0.16, 0.0], ["chime", 0.35, 1320.0, 0.14, 0.07]])


func shield_up() -> void:
	_shot("shield", [["chime", 0.5, 392.0, 0.18, 0.0], ["chime", 0.6, 587.0, 0.14, 0.1]])


## Oil: a short wet splat (dropped or driven over).
func splat(loud: bool = true) -> void:
	_shot("splat", [["splat", 0.28, 0.0, 0.35, 0.0]], 0.0 if loud else CPU_WHOOSH_DB)


## Plays the clip for `key`, rendering it from `voices` ([kind, dur, freq,
## amp, delay] each) the first time.
func _shot(key: String, voices: Array, gain_db: float = 0.0) -> void:
	if capturing:
		for v in voices:
			_add_voice(v[0], v[1], v[2], v[3], v[4])
		return
	if not _clips.has(key):
		_clips[key] = _render_clip(voices)
	if _shots.is_empty():
		return
	var p := _shots[_next_shot]
	_next_shot = (_next_shot + 1) % _shots.size()
	p.stream = _clips[key]
	p.volume_db = ONESHOT_DB + gain_db
	p.play()
	oneshot_played.emit(key.get_slice(":", 0), p)


## Renders voices (plus the echo tail) into a 16-bit stereo clip.
func _render_clip(voices: Array) -> AudioStreamWAV:
	var saved := [_voices, _echo.duplicate(), _echo_pos, _echo_lp, _lim_gain]
	_voices = []
	_echo.fill(Vector2.ZERO)
	_echo_pos = 0
	_echo_lp = Vector2.ZERO
	_lim_gain = 1.0
	var longest := 0.0
	for v in voices:
		_add_voice(v[0], v[1], v[2], v[3], v[4])
		longest = maxf(longest, v[1] + v[4])
	var frames := mix(int((longest + 0.5) * MIX_RATE))   # + echo tail
	_voices = saved[0]
	_echo = saved[1]
	_echo_pos = saved[2]
	_echo_lp = saved[3]
	_lim_gain = saved[4]
	var data := PackedByteArray()
	data.resize(frames.size() * 4)
	for i in frames.size():
		data.encode_s16(i * 4, int(clampf(frames[i].x, -1.0, 1.0) * 32767.0))
		data.encode_s16(i * 4 + 2, int(clampf(frames[i].y, -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.stereo = true
	wav.mix_rate = int(MIX_RATE)
	wav.data = data
	return wav


func _add_voice(kind: String, dur: float, freq: float, amp: float, delay: float = 0.0) -> void:
	if _voices.size() > 16:
		_voices.pop_front()
	_voices.append({"kind": kind, "t": -delay, "dur": dur, "freq": freq, "amp": amp,
		"phase": 0.0, "lp": 0.0, "pan": randf_range(-0.25, 0.25)})


# --------------------------------------------------------------------------
# Recorded players
# --------------------------------------------------------------------------

## Moves every engine and the skid toward their targets, `dt` seconds' worth.
func _step(dt: float) -> void:
	var k_fast := 1.0 - exp(-dt / 0.05)
	var k_pitch := 1.0 - exp(-dt / 0.07)
	for i in _engines.size():
		_vol[i] += (_t_vol[i] - _vol[i]) * k_fast
		_pitch[i] += (_t_pitch[i] - _pitch[i]) * k_pitch
		var p := _engines[i]
		p.volume_db = ENGINE_DB + linear_to_db(_vol[i]) if _vol[i] > 0.0005 else -80.0
		p.pitch_scale = clampf(_pitch[i], 0.3, 3.0)
	if _skid:
		_skid_level += (_skid_target - _skid_level) * k_fast
		_skid.volume_db = SKID_DB + linear_to_db(_skid_level) if _skid_level > 0.003 else -80.0
		_skid.pitch_scale = 0.85 + 0.25 * _skid_level


## Jump straight to the targets (checks).
func settle() -> void:
	_step(10.0)


func engine_player(i: int) -> AudioStreamPlayer:
	return _engines[i]


func skid_player() -> AudioStreamPlayer:
	return _skid


func impact_player() -> AudioStreamPlayer:
	return _impact


# --------------------------------------------------------------------------
# Mixer
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	_step(delta)
	# Offline render (--audio-render): the one-shots, mixed in real frame time.
	if capturing:
		_cap_frac += delta * MIX_RATE
		var n := int(_cap_frac)
		_cap_frac -= n
		if n > 0:
			capture.append_array(mix(n))


## Renders `frames` stereo samples of the current mix.
##
## Each source renders its whole block in its own loop with its state in
## locals: GDScript is far faster that way than touching arrays per sample.
func mix(frames: int) -> PackedVector2Array:
	var bl := PackedFloat32Array()
	var br := PackedFloat32Array()
	bl.resize(frames)
	br.resize(frames)
	bl.fill(0.0)
	br.fill(0.0)
	var fl := PackedFloat32Array()
	var fr := PackedFloat32Array()
	fl.resize(frames)
	fr.resize(frames)
	fl.fill(0.0)
	fr.fill(0.0)
	for voice in _voices:
		_render_voice(voice, fl, fr, frames)
	_voices = _voices.filter(func(vo: Dictionary) -> bool: return vo["t"] < vo["dur"])
	return _master(bl, br, fl, fr, frames)


func _render_voice(v: Dictionary, fl: PackedFloat32Array, fr: PackedFloat32Array, frames: int) -> void:
	var inv := 1.0 / MIX_RATE
	var t: float = v["t"]
	var dur: float = v["dur"]
	var amp: float = v["amp"]
	var base_f: float = v["freq"]
	var ph: float = v["phase"]
	var lp: float = v["lp"]
	var pan: float = v["pan"]
	var kind: String = v["kind"]
	for i in frames:
		var tt := t
		t += inv
		if tt < 0.0:
			continue
		if tt >= dur:
			break
		var s := 0.0
		match kind:
			"beep":
				# Square through a one-pole low-pass, with short attack/release ramps.
				ph += base_f * inv
				ph -= floorf(ph)
				lp += ((1.0 if ph < 0.5 else -1.0) - lp) * 0.35
				s = lp * amp * 0.55 * minf(minf(tt / 0.004, 1.0), minf((dur - tt) / 0.04, 1.0))
			"chime":
				# Triangle bell: fifth-up jump, slight vibrato, exponential decay.
				var f := base_f * (1.0 if tt < 0.12 else 1.5) * (1.0 + 0.004 * sin(tt * TAU * 6.0))
				ph += f * inv
				ph -= floorf(ph)
				var env := minf(tt / 0.005, 1.0) * exp(-tt * 5.0) * minf((dur - tt) / 0.05, 1.0)
				s = (4.0 * absf(ph - 0.5) - 1.0) * amp * env
			"splat":
				# Low-passed noise burst that drops in pitch: a wet slap.
				var e := exp(-tt * 18.0) * minf(tt / 0.003, 1.0)
				lp += ((randf() * 2.0 - 1.0) - lp) * (0.25 * exp(-tt * 6.0) + 0.03)
				s = lp * amp * e * 3.0
			"whoosh":
				# Swept-filter noise that pans across the stereo field.
				var w := sin(PI * tt / dur)
				lp += ((randf() * 2.0 - 1.0) - lp) * (0.05 + 0.4 * w)
				s = lp * amp * w * 1.6
				pan = lerpf(-0.6, 0.6, tt / dur)
		fl[i] += s * (1.0 - pan)
		fr[i] += s * (1.0 + pan)
	v["t"] = t
	v["phase"] = ph
	v["lp"] = lp
	v["pan"] = pan


## Sums the dry bus and the one-shot bus (plus its ping-pong echo), then limits.
func _master(bl: PackedFloat32Array, br: PackedFloat32Array, fl: PackedFloat32Array,
		fr: PackedFloat32Array, frames: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(frames)
	var pos := _echo_pos
	var elp_l := _echo_lp.x
	var elp_r := _echo_lp.y
	var g := _lim_gain
	var mv := master_volume
	for i in frames:
		var echoed := _echo[pos]
		elp_l += (echoed.x - elp_l) * 0.35
		elp_r += (echoed.y - elp_r) * 0.35
		_echo[pos] = Vector2(fl[i] * ECHO_SEND + elp_r * ECHO_FEEDBACK,
				fr[i] * ECHO_SEND + elp_l * ECHO_FEEDBACK)
		pos += 1
		if pos == ECHO_LEN:
			pos = 0
		var l := (bl[i] + fl[i] + elp_l) * mv
		var r := (br[i] + fr[i] + elp_r) * mv
		var peak := maxf(absf(l), absf(r)) * g
		if peak > 0.9:
			g *= 0.9 / peak
		else:
			g += (1.0 - g) * 0.0002
		out[i] = Vector2(clampf(l * g, -1.0, 1.0), clampf(r * g, -1.0, 1.0))
	_echo_pos = pos
	_echo_lp = Vector2(elp_l, elp_r)
	_lim_gain = g
	return out


## Writes captured audio (see `capturing`) to a 16-bit stereo WAV.
func save_capture(path: String) -> void:
	var data := PackedByteArray()
	data.resize(capture.size() * 4)
	for i in capture.size():
		data.encode_s16(i * 4, int(clampf(capture[i].x, -1.0, 1.0) * 32767.0))
		data.encode_s16(i * 4 + 2, int(clampf(capture[i].y, -1.0, 1.0) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.stereo = true
	wav.mix_rate = int(MIX_RATE)
	wav.data = data
	wav.save_to_wav(path)
	print("[audio] wrote %s (%.1fs)" % [path, capture.size() / MIX_RATE])
	capturing = false
	capture = PackedVector2Array()
