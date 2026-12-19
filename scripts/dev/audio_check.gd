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

	# Throttle opens the sound up; lifting off muffles it.
	sfx.set_engine(0, 0.5, false, true, 1.0)
	sfx.settle()
	var open: float = sfx.engine_cutoff(0)
	sfx.set_engine(0, 0.5, false, true, 0.0)
	sfx.settle()
	check(sfx.engine_cutoff(0) < open * 0.6, "lifting off muffles the engine (%.0f vs %.0f Hz)" % [sfx.engine_cutoff(0), open])

	# The player's car is louder than computer cars.
	sfx.set_engine(0, 0.5, false, true, 1.0)
	sfx.set_engine(1, 0.5, false, false, 1.0)
	sfx.settle()
	check(sfx.engine_player(0).volume_db > sfx.engine_player(1).volume_db + 6.0, "your engine is louder than CPU engines")
	check(absf(sfx.engine_player(0).pitch_scale - sfx.engine_player(1).pitch_scale) > 0.03, "cars have different engine notes")
	# Gas brightens your engine but never lets the recording's fizz through
	# (8 kHz made pressing gas sound cluttered), and computer engines stay
	# dark so four of them don't stack up hiss.
	check(sfx.engine_cutoff(0) <= 3000.0, "full gas opens your engine only to ~3 kHz (got %.0f Hz)" % sfx.engine_cutoff(0))
	check(sfx.engine_cutoff(1) <= 1600.0, "computer engines stay dark on full gas (got %.0f Hz)" % sfx.engine_cutoff(1))
	var lp := AudioServer.get_bus_effect(AudioServer.get_bus_index("Engine0"), 0) as AudioEffectLowPassFilter
	check(lp.db != AudioEffectFilter.FILTER_6DB, "engine filter cuts steeply (12 dB/octave or more)")

	# Pan follows the car's screen position.
	sfx.set_engine(2, 0.5, false, false, 1.0, false, -1.0)
	sfx.settle()
	check(sfx.engine_pan(2) < -0.3, "a car on the left is heard on the left (%.2f)" % sfx.engine_pan(2))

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

	# Nitro whoosh: computer cars boost a second after GO, so theirs must not
	# be full-volume noise stacking up with yours.
	sfx._voices.clear()
	sfx.whoosh()
	var mine_amp: float = sfx._voices[-1]["amp"]
	sfx.whoosh(false)
	var cpu_amp: float = sfx._voices[-1]["amp"]
	check(cpu_amp <= mine_amp * 0.35, "a computer car's nitro whoosh is quiet (%.2f vs yours %.2f)" % [cpu_amp, mine_amp])
	sfx._voices.clear()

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
