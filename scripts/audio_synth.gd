extends Node
## Procedural retro audio (autoload "Sfx").
##
## A single stereo AudioStreamGenerator is filled every frame with a software mix:
##  * one engine voice per car: band-limited saw + soft sub-octave through a
##    load-dependent low-pass, with per-cycle combustion jitter, an exhaust
##    "breath", a little gearbox (pitch drops on upshifts), free revs in the
##    air and on the start line, and stereo pan from the car's screen position
##  * gravel hiss + short crackle grains driven by how much the cars slide
##  * one-shot voices: countdown beeps, lap chime, bump thud, nitro whoosh,
##    with a light echo send
##  * a peak limiter on the master instead of an always-on soft clipper.
##
## All continuous parameters are smoothed per sample, so frame-rate hiccups or
## gear changes never produce zipper noise.

const MIX_RATE := 22050.0
const MAX_ENGINES := 4

## Upper edge (in speed01) of each gear; above the last one the engine just revs.
const GEAR_TOPS: Array[float] = [0.2, 0.42, 0.68, 1.0]
const GEAR_DOWN_HYST := 0.05
## Per-car timbre so four identical engines don't phase into one drone.
const CAR_PITCH: Array[float] = [1.0, 1.06, 0.93, 1.12]
const CAR_SUB: Array[float] = [0.3, 0.22, 0.38, 0.18]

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

var _player: AudioStreamPlayer
var _playback: AudioStreamGeneratorPlayback

# Engine targets (written by set_engine) and per-sample state, one slot per car.
var _gear := PackedInt32Array()
var _t_freq := PackedFloat32Array()
var _t_vol := PackedFloat32Array()
var _t_load := PackedFloat32Array()
var _t_pan := PackedFloat32Array()
var _freq := PackedFloat32Array()
var _vol := PackedFloat32Array()
var _load := PackedFloat32Array()
var _pan := PackedFloat32Array()
var _ph := PackedFloat32Array()
var _sub := PackedFloat32Array()
var _jit := PackedFloat32Array()
var _lp1 := PackedFloat32Array()
var _lp2 := PackedFloat32Array()

var _hiss_level: float = 0.0
var _hiss_target: float = 0.0
var _hp_l: float = 0.0
var _hp_r: float = 0.0
var _bp_l: float = 0.0
var _bp_r: float = 0.0
var _grain: float = 0.0
var _grain_lp: float = 0.0

var _voices: Array = []          # each: {kind, t, dur, freq, amp, phase, lp, pan}
var _echo := PackedVector2Array()
var _echo_pos: int = 0
var _echo_lp := Vector2.ZERO
var _lim_gain: float = 1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = MIX_RATE
	gen.buffer_length = 0.12
	_player = AudioStreamPlayer.new()
	_player.stream = gen
	_player.volume_db = -4.0
	# Web exports default to "sample" playback, which cannot play a generator.
	_player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	add_child(_player)
	_player.play()
	_playback = _player.get_stream_playback() as AudioStreamGeneratorPlayback


## Packed arrays are values in GDScript, so each one is sized by name.
func _init() -> void:
	_t_freq = _filled(40.0)
	_freq = _filled(40.0)
	_jit = _filled(1.0)
	_t_vol = _filled(0.0)
	_t_load = _filled(0.0)
	_t_pan = _filled(0.0)
	_vol = _filled(0.0)
	_load = _filled(0.0)
	_pan = _filled(0.0)
	_ph = _filled(0.0)
	_sub = _filled(0.0)
	_lp1 = _filled(0.0)
	_lp2 = _filled(0.0)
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
	_playback = null
	if _player:
		_player.stop()
		_player.stream = null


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
## airborne: wheels spin free, so revs rise. pan: -1 (left) .. 1 (right).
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
	_t_freq[index] = (46.0 + rpm * 84.0) * CAR_PITCH[index]
	var ld := thr * (0.7 if airborne else 1.0)
	_t_load[index] = ld + (0.3 if boosting else 0.0)
	_t_vol[index] = (0.2 if loud else 0.06) * (0.55 + 0.25 * clampf(s, 0.0, 1.0) + 0.2 * ld)
	_t_pan[index] = clampf(pan, -1.0, 1.0) * 0.6


func silence_engines() -> void:
	_t_vol.fill(0.0)
	_hiss_target = 0.0


func set_hiss(level: float) -> void:
	_hiss_target = clampf(level, 0.0, 1.0)


func beep(freq: float = 440.0, dur: float = 0.18) -> void:
	_add_voice("beep", dur, freq, 0.2)


func lap_chime() -> void:
	_add_voice("chime", 0.6, 660.0, 0.2)


func finish_fanfare() -> void:
	_add_voice("chime", 0.6, 523.0, 0.18)
	_add_voice("chime", 0.9, 784.0, 0.16, 0.18)


func thud(strength: float = 1.0) -> void:
	var amp := clampf(0.15 + 0.3 * strength, 0.1, 0.45)
	# Scrapes and pile-ups report a hit every physics frame: fold hits that come
	# within 70 ms of the last thud into it instead of stacking noise bursts.
	for v in _voices:
		if v["kind"] == "thud" and v["t"] < 0.07:
			v["amp"] = maxf(v["amp"], amp)
			return
	_add_voice("thud", 0.25, 90.0, amp)


func whoosh() -> void:
	_add_voice("whoosh", 0.6, 0.0, 0.25)


func _add_voice(kind: String, dur: float, freq: float, amp: float, delay: float = 0.0) -> void:
	if _voices.size() > 16:
		_voices.pop_front()
	_voices.append({"kind": kind, "t": -delay, "dur": dur, "freq": freq, "amp": amp,
		"phase": 0.0, "lp": 0.0, "pan": randf_range(-0.25, 0.25)})


# --------------------------------------------------------------------------
# Mixer
# --------------------------------------------------------------------------

func _process(delta: float) -> void:
	if capturing:
		_cap_frac += delta * MIX_RATE
		var n := int(_cap_frac)
		_cap_frac -= n
		if n > 0:
			capture.append_array(mix(n))
		return
	if _playback == null:
		return
	var frames := _playback.get_frames_available()
	if frames <= 0:
		return
	if muted:
		_voices.clear()
		var silence := PackedVector2Array()
		silence.resize(frames)
		silence.fill(Vector2.ZERO)
		_playback.push_buffer(silence)
		return
	_playback.push_buffer(mix(frames))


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
	for k in MAX_ENGINES:
		_render_engine(k, bl, br, frames)
	_render_gravel(bl, br, frames)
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


func _render_engine(k: int, bl: PackedFloat32Array, br: PackedFloat32Array, frames: int) -> void:
	var v := _vol[k]
	var tv := _t_vol[k]
	if v < 0.0005 and tv < 0.0005:
		_vol[k] = tv
		return
	var inv := 1.0 / MIX_RATE
	# Smoothing and filter coefficients update every 16 samples (~1.4 kHz):
	# still zipper-free, and much cheaper in GDScript than per sample.
	var blk := 16.0 * inv
	var k_freq := 1.0 - exp(-blk / 0.045)
	var k_vol := 1.0 - exp(-blk / 0.03)
	var k_load := 1.0 - exp(-blk / 0.06)
	var f := _freq[k]
	var tf := _t_freq[k]
	var ld := _load[k]
	var tl := _t_load[k]
	var ph := _ph[k]
	var sp := _sub[k]
	var jit := _jit[k]
	var y1 := _lp1[k]
	var y2 := _lp2[k]
	var sub_amt: float = CAR_SUB[k]
	# Pan moves slowly; once per block is smooth enough.
	_pan[k] = lerpf(_pan[k], _t_pan[k], 0.3)
	var gl := sqrt(0.5 * (1.0 - _pan[k]))
	var gr := sqrt(0.5 * (1.0 + _pan[k]))
	# Exhaust puffs are inaudible under the quiet AI engines: skip the noise there.
	var puffs := tv > 0.1 or v > 0.1
	var a := 0.0
	for i in frames:
		if (i & 15) == 0:
			v += (tv - v) * k_vol
			f += (tf - f) * k_freq
			ld += (tl - ld) * k_load
			a = minf(f * (2.5 + 8.0 * ld), 3000.0) * TAU * inv
			a = a / (1.0 + a)
		var dt := f * jit * inv
		ph += dt
		if ph >= 1.0:
			ph -= 1.0
			# New combustion cycle: rougher at low revs and under load.
			jit = 1.0 + (randf() - 0.5) * (0.09 - 0.05 * minf(f / 100.0, 1.0) + 0.04 * ld)
		# PolyBLEP saw: removes the aliasing that made the old one fizz.
		var saw := 2.0 * ph - 1.0
		if ph < dt:
			var x := ph / dt
			saw -= x + x - x * x - 1.0
		elif ph > 1.0 - dt:
			var x := (ph - 1.0) / dt
			saw -= x * x + x + x + 1.0
		# Sub-octave triangle: the lumpy four-stroke beat, without square-wave edges.
		sp += dt * 0.5
		if sp >= 1.0:
			sp -= 1.0
		var tri := 4.0 * absf(sp - 0.5) - 1.0
		var src := saw * 0.7 + tri * sub_amt
		if puffs:
			# Exhaust breath: a noise puff at each firing.
			var q := 1.0 - ph
			src += (randf() - 0.5) * q * q * (0.35 + 0.5 * ld)
		# Two-pole low-pass (a, above): on-throttle opens up, off-throttle is muffled.
		y1 += (src - y1) * a
		y2 += (y1 - y2) * a
		var e := y2 * v * jit
		bl[i] += e * gl
		br[i] += e * gr
	_vol[k] = v
	_freq[k] = f
	_load[k] = ld
	_ph[k] = ph
	_sub[k] = sp
	_jit[k] = jit
	_lp1[k] = y1
	_lp2[k] = y2


## Gravel: band-passed stereo hiss plus short crackle grains.
func _render_gravel(bl: PackedFloat32Array, br: PackedFloat32Array, frames: int) -> void:
	var hl := _hiss_level
	var ht := _hiss_target
	if hl < 0.005 and ht < 0.005:
		_hiss_level = ht
		return
	var k_hiss := 1.0 - exp(-1.0 / (MIX_RATE * 0.05))
	var hp_l := _hp_l
	var hp_r := _hp_r
	var bp_l := _bp_l
	var bp_r := _bp_r
	var grain := _grain
	var glp := _grain_lp
	for i in frames:
		hl += (ht - hl) * k_hiss
		var nl := randf() - 0.5
		var nr := randf() - 0.5
		hp_l += (nl - hp_l) * 0.25
		hp_r += (nr - hp_r) * 0.25
		bp_l += ((nl - hp_l) - bp_l) * 0.45
		bp_r += ((nr - hp_r) - bp_r) * 0.45
		if randf() < hl * 0.004:
			grain = 0.6 + randf() * 0.6
		grain *= 0.985
		glp += ((randf() - 0.5) * grain - glp) * 0.5
		var c := glp * hl * 0.38
		bl[i] += bp_l * hl * 0.19 + c
		br[i] += bp_r * hl * 0.19 + c
	_hiss_level = hl
	_hp_l = hp_l
	_hp_r = hp_r
	_bp_l = bp_l
	_bp_r = bp_r
	_grain = grain
	_grain_lp = glp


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
			"thud":
				# Falling sine body + a short, dark noise crunch.
				ph += base_f * (1.0 - tt / dur * 0.6) * inv
				ph -= floorf(ph)
				var env := 1.0 - tt / dur
				lp += ((randf() * 2.0 - 1.0) - lp) * 0.18
				var crunch := lp * maxf(0.0, 1.0 - tt / 0.06)
				s = (sin(ph * TAU) * env * env + crunch) * amp * minf(tt / 0.002, 1.0)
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
