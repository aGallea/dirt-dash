extends SceneTree
## Headless checks for the recorded-sound side of Sfx (engines, skid, impacts).
## Run: godot --headless --path . -s res://scripts/dev/audio_check.gd

const SfxScript := preload("res://scripts/audio_synth.gd")

var _fails := 0
var _checks := 0


func check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		print("[audio_check] FAILED: ", what)


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var sfx: Node = SfxScript.new()
	root.add_child(sfx)
	await process_frame

	# Each engine plays the recorded loop.
	for i in SfxScript.MAX_ENGINES:
		var p: AudioStreamPlayer = sfx.engine_player(i)
		check(p != null and p.stream != null, "engine %d has a recording" % i)
	var loop: AudioStream = sfx.engine_player(0).stream
	check(loop is AudioStreamOggVorbis and (loop as AudioStreamOggVorbis).loop, "engine recording loops")

	# Pitch follows revs: faster in a gear = higher; an upshift drops it.
	var pitch := func(speed: float, thr: float = 1.0) -> float:
		sfx.set_engine(0, speed, false, true, thr)
		sfx.settle()
		return sfx.engine_player(0).pitch_scale
	var idle: float = pitch.call(0.0, 0.0)
	var top1: float = pitch.call(0.19)
	var second: float = pitch.call(0.23)
	check(top1 > idle * 1.4, "revving up in first raises the pitch (%.2f -> %.2f)" % [idle, top1])
	check(second < top1 * 0.85, "upshift drops the pitch (%.2f -> %.2f)" % [top1, second])
	var flat_out: float = pitch.call(1.0)
	check(flat_out < 2.6, "top speed stays below chipmunk pitch (%.2f)" % flat_out)
	check(idle > 0.5, "idle isn't a slowed-down rumble (%.2f)" % idle)

	# Gas is heard: full throttle is louder than lifting off at the same speed.
	sfx.set_engine(0, 0.5, false, true, 0.0)
	sfx.settle()
	var lift_db: float = sfx.engine_player(0).volume_db
	sfx.set_engine(0, 0.5, false, true, 1.0)
	sfx.settle()
	check(sfx.engine_player(0).volume_db > lift_db + 2.5, "gas is louder than lifting off (%.1f vs %.1f dB)" % [sfx.engine_player(0).volume_db, lift_db])

	# The player's car is louder than computer cars.
	sfx.set_engine(1, 0.5, false, false, 1.0)
	sfx.settle()
	check(sfx.engine_player(0).volume_db > sfx.engine_player(1).volume_db + 6.0, "your engine is louder than CPU engines")
	check(absf(sfx.engine_player(0).pitch_scale - sfx.engine_player(1).pitch_scale) > 0.03, "cars have different engine notes")

	# Web: the browser must play every sound itself ("Sample" playback). Godot
	# mixing on the game thread ("Stream") crackles whenever a frame runs late.
	# (The project setting numbers its options 0 = Stream, 1 = Sample.)
	check(int(ProjectSettings.get_setting("audio/general/default_playback_type.web", 0)) == 1, "web plays sounds as browser samples")
	var players := sfx.find_children("*", "AudioStreamPlayer", true, false)
	check(players.size() >= SfxScript.MAX_ENGINES + 2, "found the sound players (%d)" % players.size())
	for p: AudioStreamPlayer in players:
		check(p.playback_type == AudioServer.PLAYBACK_TYPE_DEFAULT, "%s doesn't force Godot-side mixing" % p.name)
		check(not (p.stream is AudioStreamGenerator), "%s plays a recording, not a live generator" % p.name)
		check(p.bus == "Master", "%s needs no effect bus (samples can't use effects)" % p.name)

	# Silence.
	sfx.silence_engines()
	sfx.settle()
	for i in SfxScript.MAX_ENGINES:
		check(sfx.engine_player(i).volume_db < -60.0, "silence_engines quiets engine %d" % i)

	# Out-of-range engine index is ignored.
	sfx.set_engine(SfxScript.MAX_ENGINES, 0.5, false, true, 1.0)
	check(true, "out-of-range engine index doesn't crash")

	# Skid follows sliding.
	sfx.set_hiss(0.0)
	sfx.settle()
	var quiet: float = sfx.skid_player().volume_db
	sfx.set_hiss(1.0)
	sfx.settle()
	check(sfx.skid_player().stream != null and sfx.skid_player().volume_db > quiet + 20.0, "sliding plays the skid recording")

	# One-shots (beeps, chimes, whoosh) are clips rendered once at startup.
	var shots: Array = []
	sfx.oneshot_played.connect(func(kind: String, p: AudioStreamPlayer) -> void: shots.append([kind, p.stream, p.volume_db]))
	sfx.beep(440.0, 0.2)
	sfx.beep(880.0, 0.55)
	sfx.lap_chime()
	sfx.finish_fanfare()
	sfx.whoosh()
	sfx.whoosh(false)
	check(shots.size() == 6, "every one-shot plays (got %d)" % shots.size())
	for sh in shots:
		check(sh[1] is AudioStreamWAV and (sh[1] as AudioStreamWAV).data.size() > 1000, "%s is a rendered clip" % sh[0])
	if shots.size() == 6:
		check(shots[0][1] != shots[1][1], "different beeps are different clips")
		# Computer cars boost a second after GO: theirs must not be full-volume
		# noise stacking up with yours.
		check(shots[5][2] <= shots[4][2] - 9.0, "a computer car's nitro whoosh is quiet (%.1f vs yours %.1f dB)" % [shots[5][2], shots[4][2]])
	sfx.beep(440.0, 0.2)
	check(shots.size() == 7 and shots[6][1] == shots[0][1], "the same beep reuses its clip")

	# Item sounds: pickup, shield, oil splat (quiet for computer cars).
	shots.clear()
	sfx.item_pickup()
	sfx.shield_up()
	sfx.splat()
	sfx.splat(false)
	check(shots.size() == 4, "every item sound plays (got %d)" % shots.size())
	for sh in shots:
		var wav := sh[1] as AudioStreamWAV
		check(wav != null and wav.data.size() > 1000, "%s is a rendered clip" % sh[0])
		if wav != null:
			var peak := 0
			for i in range(0, wav.data.size() - 1, 2):
				peak = maxi(peak, absi(wav.data.decode_s16(i)))
			check(peak > 1500 and peak < 32700, "%s is audible and doesn't clip (peak %d)" % [sh[0], peak])
	if shots.size() == 4:
		check(shots[3][2] <= shots[2][2] - 9.0, "a computer car's oil splat is quiet")

	# Impacts: recorded, louder for harder hits, and pile-ups fold into one.
	var plays := [0]
	sfx.impact_played.connect(func() -> void: plays[0] += 1)
	sfx.thud(0.3)
	var soft: float = sfx.impact_player().volume_db
	sfx.thud(1.0)
	check(plays[0] == 1, "two hits within 70 ms play one impact (got %d)" % plays[0])
	OS.delay_msec(100)   # real time: headless timers run faster than the wall clock
	sfx.thud(1.0)
	check(plays[0] == 2, "a later hit plays again (got %d)" % plays[0])
	check(sfx.impact_player().volume_db > soft + 3.0, "harder hits are louder")
	check(sfx.impact_player().stream != null, "impact uses the recording")

	sfx.shutdown()
	sfx.queue_free()
	await process_frame
	print("[audio_check] %d checks, %d failed" % [_checks, _fails])
	print("[audio_check] ", "PASS" if _fails == 0 else "FAIL")
	quit(0 if _fails == 0 else 1)
