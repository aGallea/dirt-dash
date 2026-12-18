extends Node
## Procedural retro audio (autoload "Sfx").
##
## A single AudioStreamGenerator is filled every frame with a software mix:
##  * one buzzy engine voice per car (pitch follows speed, louder for humans)
##  * gravel hiss + crackle driven by how much the cars are sliding
##  * one-shot voices: countdown beeps, lap chime, bump thud, nitro whoosh.

const MIX_RATE := 22050.0
const MAX_ENGINES := 4

var muted: bool = false
var master_volume: float = 0.8

var _player: AudioStreamPlayer
var _playback: AudioStreamGeneratorPlayback
var _engines: Array = []        # each: {freq, target_freq, vol, target_vol, phase, phase2}
var _hiss_level: float = 0.0
var _hiss_target: float = 0.0
var _lp: float = 0.0
var _lp2: float = 0.0
var _voices: Array = []          # each: {kind, t, dur, freq, amp, phase, lp}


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
	for i in MAX_ENGINES:
		_engines.append({"freq": 50.0, "target_freq": 50.0, "vol": 0.0, "target_vol": 0.0, "phase": 0.0, "phase2": 0.0})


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


## speed01: 0..1 of top speed. boost raises pitch. loud: player cars are louder.
func set_engine(index: int, speed01: float, boosting: bool, loud: bool, throttle: float) -> void:
	if index < 0 or index >= MAX_ENGINES:
		return
	var e: Dictionary = _engines[index]
	var f := 38.0 + speed01 * 95.0 + (25.0 if boosting else 0.0) + maxf(throttle, 0.0) * 6.0
	e["target_freq"] = f
	e["target_vol"] = (0.11 if loud else 0.035) * (0.55 + 0.45 * clampf(speed01 + throttle * 0.2, 0.0, 1.0))


func silence_engines() -> void:
	for e in _engines:
		e["target_vol"] = 0.0
	_hiss_target = 0.0


func set_hiss(level: float) -> void:
	_hiss_target = clampf(level, 0.0, 1.0)


func beep(freq: float = 440.0, dur: float = 0.18) -> void:
	_add_voice("beep", dur, freq, 0.22)


func lap_chime() -> void:
	_add_voice("chime", 0.45, 660.0, 0.18)


func finish_fanfare() -> void:
	_add_voice("chime", 0.5, 523.0, 0.18)
	_add_voice("chime", 0.7, 784.0, 0.14, 0.18)


func thud(strength: float = 1.0) -> void:
	_add_voice("thud", 0.22, 90.0, clampf(0.15 + 0.3 * strength, 0.1, 0.45))


func whoosh() -> void:
	_add_voice("whoosh", 0.6, 0.0, 0.25)


func _add_voice(kind: String, dur: float, freq: float, amp: float, delay: float = 0.0) -> void:
	if _voices.size() > 16:
		_voices.pop_front()
	_voices.append({"kind": kind, "t": -delay, "dur": dur, "freq": freq, "amp": amp, "phase": 0.0, "lp": 0.0})


# --------------------------------------------------------------------------
# Mixer
# --------------------------------------------------------------------------

var capturing := false
var capture := PackedVector2Array()
var _cap_frac := 0.0

func _process(_delta: float) -> void:
	if _playback == null and not capturing:
		return
	var frames := 0
	if capturing:
		_cap_frac += _delta * MIX_RATE
		frames = int(_cap_frac)
		_cap_frac -= frames
	else:
		frames = _playback.get_frames_available()
	if frames <= 0:
		return
	if muted:
		for i in frames:
			_playback.push_frame(Vector2.ZERO)
		_voices.clear()
		return
	# Smooth engine parameters once per chunk.
	for e in _engines:
		e["freq"] = lerpf(e["freq"], e["target_freq"], 0.25)
		e["vol"] = lerpf(e["vol"], e["target_vol"], 0.2)
	_hiss_level = lerpf(_hiss_level, _hiss_target, 0.3)
	var inv := 1.0 / MIX_RATE

	var eng_f := PackedFloat32Array()
	var eng_v := PackedFloat32Array()
	var eng_p := PackedFloat32Array()
	var eng_p2 := PackedFloat32Array()
	for e in _engines:
		eng_f.append(e["freq"])
		eng_v.append(e["vol"])
		eng_p.append(e["phase"])
		eng_p2.append(e["phase2"])

	for i in frames:
		var s := 0.0
		# Engines: saw + half-rate square = retro buzz.
		for k in MAX_ENGINES:
			var v := eng_v[k]
			if v < 0.001:
				continue
			var ph := eng_p[k] + eng_f[k] * inv
			ph -= floorf(ph)
			eng_p[k] = ph
			var ph2 := eng_p2[k] + eng_f[k] * 0.5 * inv
			ph2 -= floorf(ph2)
			eng_p2[k] = ph2
			s += v * ((ph * 2.0 - 1.0) * 0.55 + (0.45 if ph2 < 0.5 else -0.45))
		# Gravel hiss: high-passed noise + random crackle.
		if _hiss_level > 0.01:
			var n := randf() * 2.0 - 1.0
			_lp += (n - _lp) * 0.35
			var hiss := (n - _lp) * 0.6
			if randf() < _hiss_level * 0.015:
				hiss += (randf() - 0.5) * 2.5
			s += hiss * _hiss_level * 0.16
		# One-shots
		for voice in _voices:
			s += _voice_sample(voice, inv)
		s *= master_volume
		s = s / (1.0 + absf(s))  # soft clip
		if capturing:
			capture.append(Vector2(s, s))
		else:
			_playback.push_frame(Vector2(s, s))

	for k in MAX_ENGINES:
		_engines[k]["phase"] = eng_p[k]
		_engines[k]["phase2"] = eng_p2[k]
	_voices = _voices.filter(func(vo: Dictionary) -> bool: return vo["t"] < vo["dur"])


func _voice_sample(v: Dictionary, inv: float) -> float:
	var t: float = v["t"]
	v["t"] = t + inv
	if t < 0.0:
		return 0.0
	var dur: float = v["dur"]
	if t >= dur:
		return 0.0
	var amp: float = v["amp"]
	var env := 1.0 - t / dur
	var ph: float = v["phase"]
	match v["kind"]:
		"beep":
			ph += float(v["freq"]) * inv
			v["phase"] = ph - floorf(ph)
			var sq := 1.0 if fmod(ph, 1.0) < 0.5 else -1.0
			return sq * amp * (1.0 if t < dur - 0.03 else env * 4.0) * 0.6
		"chime":
			var f: float = v["freq"] * (1.0 if t < dur * 0.35 else 1.5)
			ph += f * inv
			v["phase"] = ph - floorf(ph)
			var tri := 4.0 * absf(fmod(ph, 1.0) - 0.5) - 1.0
			return tri * amp * env
		"thud":
			var f2: float = v["freq"] * (1.0 - t / dur * 0.6)
			ph += f2 * inv
			v["phase"] = ph - floorf(ph)
			var body := sin(ph * TAU) * env * env
			var crunch := (randf() * 2.0 - 1.0) * maxf(0.0, 1.0 - t / 0.05)
			return (body + crunch * 0.6) * amp
		"whoosh":
			var lp: float = v["lp"]
			var cutoff := 0.05 + 0.4 * sin(PI * t / dur)
			lp += ((randf() * 2.0 - 1.0) - lp) * cutoff
			v["lp"] = lp
			return lp * amp * sin(PI * t / dur) * 1.6
	return 0.0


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
