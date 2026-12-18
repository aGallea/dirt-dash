extends Node
## Game flow: menu (with an attract-mode race behind it) -> race -> results.
##
## Command-line helpers (pass after `--`):
##   --autotest        AI-only races on every track + an input smoke test; exits 0/1.
##   --shot=<dir>      Saves menu / race / results screenshots to <dir> (needs a display).
##   --demo=<seconds>  Plays an AI-driven 2P race on track --track=<i> then quits.
##                     Pair with --write-movie to record gameplay footage with sound
##                     (--audio-render=<file.wav> writes only the synthesized beeps,
##                     chimes and whooshes; engines, skids and crashes are recordings).
##   --touch           Starts in touch mode (phone layout) without touching the screen.
##   --online-check=<ws://relay>  Online client checks against a local relay; exits 0/1.

enum Mode { MENU, RACE, RESULTS }

const RaceScene := preload("res://scenes/Race.tscn")

var mode: Mode = Mode.MENU
var race: Race
var track_index: int = 0
var laps: int = GameConfig.DEFAULT_LAPS
var last_humans: int = 1
var demo_humans: bool = false   ## Screenshot mode: "human" cars are AI-driven.

var _ui: CanvasLayer
var _hud: RaceHUD
var _menu: MainMenu
var _results: FinishScreen
var _dim: ColorRect
var _touch: TouchControls
var _rotate: RotateOverlay
var _update_waiting: bool = false   ## A newer web build is ready; applied at the menu.
## Applies a waiting web update (reloads the page); swapped out by the autotest.
var _pwa_update: Callable = JavaScriptBridge.pwa_update


func _ready() -> void:
	InputSetup.setup()
	GameSettings.load_from()
	if GameSettings.muted:
		Sfx.set_muted(true)
	_ui = CanvasLayer.new()
	_ui.layer = 10
	add_child(_ui)
	_hud = RaceHUD.new()
	_ui.add_child(_hud)
	_dim = ColorRect.new()
	_dim.color = Color(0, 0, 0, 0.35)
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(_dim)
	_touch = TouchControls.new()
	_touch.visible = false
	_touch.muted = Sfx.muted
	_touch.menu_pressed.connect(func() -> void:
		if mode != Mode.MENU:
			show_menu())
	_touch.mute_pressed.connect(toggle_mute)
	_touch.touch_mode_started.connect(_on_touch_mode_started)
	# Ask for fullscreen on every tap until we have it: the first request can be
	# refused, and players can leave fullscreen (Android back gesture).
	_touch.touched.connect(func() -> void: WebShell.request_fullscreen(self))
	_ui.add_child(_touch)
	# Own layer so it covers menus and results too.
	var top := CanvasLayer.new()
	top.layer = 50
	add_child(top)
	_rotate = RotateOverlay.new()
	top.add_child(_rotate)
	if OS.has_feature("web"):
		# The installed web app caches the game: pick up new deploys, but never mid-race.
		JavaScriptBridge.pwa_update_available.connect(_on_web_update)
		if JavaScriptBridge.pwa_needs_update():
			_on_web_update()
	_menu = MainMenu.new()
	_ui.add_child(_menu)
	_results = FinishScreen.new()
	_results.visible = false
	_ui.add_child(_results)

	_menu.play_requested.connect(start_race)
	_menu.track_changed.connect(_on_track_changed)
	_menu.sound_toggled.connect(toggle_mute)
	_results.rematch_requested.connect(func() -> void: start_race(last_humans))
	_results.menu_requested.connect(show_menu)

	var args := OS.get_cmdline_user_args()
	if "--touch" in args or WebShell.is_mobile():
		TouchControls.touch_mode = true
		_on_touch_mode_started.call_deferred()
	for a in args:
		if a == "--autotest":
			_run_autotest.call_deferred()
			return
		if a.begins_with("--shot="):
			_run_screenshots.call_deferred(a.substr(7))
			return
		if a.begins_with("--online-check="):
			_run_online_check.call_deferred(a.substr(15))
			return
		if a.begins_with("--demo="):
			var t_idx := 0
			for b in args:
				if b.begins_with("--track="):
					t_idx = int(b.substr(8))
			_run_demo.call_deferred(float(a.substr(7)), t_idx)
			return
	show_menu()


# --------------------------------------------------------------------------
# Flow
# --------------------------------------------------------------------------

func show_menu() -> void:
	mode = Mode.MENU
	_results.visible = false
	_menu.visible = true
	_dim.visible = true
	_hud.visible = false
	_touch.visible = false
	Sfx.silence_engines()
	_new_race(0, laps, true)
	_menu.grab()
	_apply_waiting_update()


func start_race(humans: int) -> void:
	last_humans = humans
	track_index = _menu.track_index
	laps = _menu.laps
	mode = Mode.RACE
	_menu.visible = false
	_results.visible = false
	_dim.visible = false
	_hud.visible = true
	_touch.steer_mode = GameSettings.controls
	_touch.visible = true
	get_viewport().gui_release_focus()
	_new_race(humans, laps, false)
	_hud.bind(race)


func _new_race(humans: int, lap_count: int, attract: bool) -> void:
	if race:
		race.queue_free()
		remove_child(race)
	race = RaceScene.instantiate()
	add_child(race)
	move_child(race, 0)
	race.setup(GameConfig.TRACKS[track_index], humans, lap_count, attract, null if attract else _touch)
	if demo_humans:
		for car in race.cars:
			if car.is_human:
				car.driver = AIDriver.new(0.97)
	race.race_finished.connect(_on_race_finished.bind(race))


func _on_race_finished(results: Array, which: Race) -> void:
	if which != race:
		return
	if race.attract_mode:
		_new_race(0, laps, true)  # loop the demo
		return
	mode = Mode.RESULTS
	_touch.visible = false
	Sfx.silence_engines()
	_hud.visible = true
	_dim.visible = true
	_results.show_results(results, race.track.name, race.total_laps)


func _on_track_changed(i: int) -> void:
	track_index = i
	if mode == Mode.MENU:
		_new_race(0, laps, true)


## Mute/unmute from any control (M key, menu row, touch button) and remember it.
func toggle_mute() -> void:
	Sfx.toggle_mute()
	GameSettings.muted = Sfx.muted
	GameSettings.save_to()
	_touch.muted = Sfx.muted
	_menu._refresh()


## A newer web build is waiting. Apply it the next time the player comes back to
## the menu, so the page never reloads mid-race or while they pick a track.
func _on_web_update() -> void:
	_update_waiting = true


func _apply_waiting_update() -> void:
	if not _update_waiting:
		return
	# Reloads the page on success; if it can't, stay on this build.
	if _pwa_update.call() != OK:
		_update_waiting = false


func _on_touch_mode_started() -> void:
	_rotate.refresh()
	_hud.queue_redraw()
	_menu.apply_touch_mode()
	_results.apply_touch_mode()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_mute"):
		toggle_mute()
	elif event.is_action_pressed("back_to_menu") and mode != Mode.MENU:
		show_menu()


# --------------------------------------------------------------------------
# Self tests
# --------------------------------------------------------------------------

## Web update flow, with the browser call replaced by a counter.
func _check_web_update_path() -> bool:
	var ok := true
	var calls := [0]
	var result := [OK]
	_pwa_update = func() -> Error:
		calls[0] += 1
		return result[0]
	# An update found while in the menu must not reload under the player's finger.
	show_menu()
	_on_web_update()
	if calls[0] != 0 or not _update_waiting:
		print("   FAIL: update applied while browsing the menu")
		ok = false
	# Back from a race: the menu is fully shown, then the update is applied.
	start_race(1)
	show_menu()
	if calls[0] != 1 or mode != Mode.MENU or not _menu.visible or _touch.visible or _hud.visible:
		print("   FAIL: returning to the menu with an update waiting (calls=%d menu=%s)" % [calls[0], _menu.visible])
		ok = false
	# A failed update must not leave the game stuck: stay on this build.
	_update_waiting = true
	result[0] = FAILED
	start_race(1)
	show_menu()
	if _update_waiting or not _menu.visible:
		print("   FAIL: failed update left the game stuck")
		ok = false
	_pwa_update = JavaScriptBridge.pwa_update
	_update_waiting = false
	print("[autotest] web update path: ", "ok" if ok else "FAIL")
	return ok


## An online grid of 2 players + 3 computer cars, seen from the host (pid "a").
func _check_online_roster() -> bool:
	var ok := true
	var r: Race = RaceScene.instantiate()
	add_child(r)
	if not r.has_method("setup_online"):
		print("   FAIL: Race.setup_online missing")
		r.queue_free()
		print("[autotest] online roster: FAIL")
		return false
	var grid := [
		{"car": 0, "pid": "a", "name": "Asaf"},
		{"car": 1, "pid": "b", "name": "Dana"},
		{"car": 2, "pid": null, "name": "CPU 1"},
		{"car": 3, "pid": null, "name": "CPU 2"},
		{"car": 4, "pid": null, "name": "CPU 3"},
	]
	r.call("setup_online", GameConfig.TRACKS[0], 3, grid, "a", true, 1234, null)
	var fails: Array[String] = []
	if r.cars.size() != 5:
		fails.append("expected 5 cars, got %d" % r.cars.size())
	else:
		var local: Array[int] = []
		for c in r.cars:
			if c.get("local"):
				local.append(c.car_index)
		if local != [0, 2, 3, 4]:
			fails.append("local cars %s" % [local])
		if r.cars[1].driver != null:
			fails.append("remote car has a driver")
		for i in 5:
			if r.cars[i].get("display_name") != grid[i]["name"]:
				fails.append("car %d name %s" % [i, r.cars[i].get("display_name")])
			if bool(r.cars[i].get("is_you")) != (i == 0):
				fails.append("car %d is_you wrong" % i)
		var res: Array = r.get_results()
		if res.size() != 5 or not res[0].has("car"):
			fails.append("results lack car index")
	var cols: Array = GameConfig.CAR_COLORS
	if cols.size() != 10:
		fails.append("%d car colours" % cols.size())
	for i in cols.size():
		for j in range(i + 1, cols.size()):
			var a: Color = cols[i]
			var b: Color = cols[j]
			if Vector3(a.r - b.r, a.g - b.g, a.b - b.b).length() < 0.25:
				fails.append("colours %d and %d too alike" % [i, j])
	for f in fails:
		print("   FAIL: ", f)
	ok = fails.is_empty()
	r.queue_free()
	print("[autotest] online roster: ", "ok" if ok else "FAIL")
	return ok


func _run_autotest() -> void:
	var ok := _check_web_update_path()
	ok = _check_online_roster() and ok
	_menu.visible = false
	for i in GameConfig.TRACKS.size():
		track_index = i
		_new_race(0, 2, false)
		var t0 := Time.get_ticks_msec()
		var deck_frames := 0
		var tunnel_frames := 0
		var max_air := 0.0
		while race.state != Race.State.FINISHED and race.race_time < 300.0:
			await get_tree().physics_frame
			for c in race.cars:
				deck_frames += 1 if c.on_deck else 0
				tunnel_frames += 1 if c.in_tunnel else 0
				max_air = maxf(max_air, c.air_height())
		var res := race.get_results()
		var jumps := 0
		for c in race.cars:
			jumps += c.jumps
		print("[autotest] %s: race_time=%.1fs (%d ms wall) jumps=%d max_air=%.0fpx deck_frames=%d tunnel_frames=%d" % [
			race.track.name, race.race_time, Time.get_ticks_msec() - t0, jumps, max_air, deck_frames, tunnel_frames])
		if not race.track.ramps.is_empty() and jumps == 0:
			print("   FAIL: no car ever left the ground on a track with ramps")
			ok = false
		if not race.track.bridges.is_empty() and deck_frames == 0:
			print("   FAIL: no car drove over the bridge")
			ok = false
		if not race.track.tunnels.is_empty() and tunnel_frames == 0:
			print("   FAIL: no car drove through the tunnel")
			ok = false
		for r in res:
			print("   %s %-6s finished=%s time=%s best=%s" % [GameConfig.ordinal(r["place"]), r["name"], r["finished"],
				GameConfig.format_time(r["time"]), GameConfig.format_time(r["best_lap"])])
			if not r["finished"]:
				ok = false
	# Input smoke test: 2P race, hold P1 throttle + P2 throttle/right after GO.
	track_index = 0
	_new_race(2, 1, false)
	while race.state == Race.State.COUNTDOWN:
		await get_tree().physics_frame
	var p1 := race.cars[0]
	var p2 := race.cars[1]
	var start1 := p1.global_position
	var start2 := p2.global_position
	Input.action_press("p1_up")
	Input.action_press("p2_up")
	for k in 60:
		await get_tree().physics_frame
	Input.action_press("p1_nitro")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_nitro")
	var boosted := p1.is_boosting() and p1.nitro_pips == p1.nitro_max_pips - 1
	for k in 30:
		await get_tree().physics_frame
	Input.action_release("p1_up")
	Input.action_release("p2_up")
	var moved1 := p1.global_position.distance_to(start1)
	var moved2 := p2.global_position.distance_to(start2)
	print("[autotest] input: P1 moved %.0fpx (boost fired: %s), P2 moved %.0fpx" % [moved1, boosted, moved2])
	if moved1 < 80.0 or moved2 < 80.0 or not boosted:
		ok = false
	print("[autotest] RESULT: ", "PASS" if ok else "FAIL")
	Sfx.shutdown()
	await get_tree().create_timer(0.2).timeout  # let the audio server release the stream
	get_tree().quit(0 if ok else 1)


func _run_online_check(url: String) -> void:
	_menu.visible = false
	# Never hang CI: a broken check fails after 90 s.
	get_tree().create_timer(90.0).timeout.connect(func() -> void:
		print("[online_check] FAIL (timed out)")
		get_tree().quit(1))
	var script: GDScript = load("res://scripts/dev/online_check.gd")
	if script == null or not script.can_instantiate():
		print("[online_check] FAIL (check script did not load)")
		get_tree().quit(1)
		return
	var checker: Node = script.new()
	add_child(checker)
	var ok: bool = await checker.run(url)
	get_tree().quit(0 if ok else 1)


func _run_screenshots(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	Sfx.set_muted(true)
	demo_humans = true
	show_menu()
	await get_tree().create_timer(6.0).timeout
	await _save_shot(dir + "/menu.png")
	_menu.track_index = 0
	start_race(1)
	await get_tree().create_timer(2.0).timeout
	await _save_shot(dir + "/countdown.png")
	await get_tree().create_timer(9.0).timeout
	await _save_shot(dir + "/race_red_canyon.png")
	for ti in range(1, GameConfig.TRACKS.size()):
		_menu.track_index = ti
		start_race(2)
		await get_tree().create_timer(12.0).timeout
		await _save_shot(dir + "/race_%s.png" % race.track.name.to_snake_case())
	_menu.track_index = 0
	_menu.laps = 1
	start_race(1)
	while mode != Mode.RESULTS:
		await get_tree().process_frame
	await get_tree().create_timer(1.0).timeout
	await _save_shot(dir + "/results.png")
	Sfx.shutdown()
	await get_tree().create_timer(0.2).timeout
	get_tree().quit()


func _run_demo(seconds: float, t_idx: int) -> void:
	demo_humans = true
	_menu.track_index = clampi(t_idx, 0, GameConfig.TRACKS.size() - 1)
	start_race(2)
	var wav_path := ""
	for b in OS.get_cmdline_user_args():
		if b.begins_with("--audio-render="):
			wav_path = b.substr(15)
			Sfx.capturing = true
	await get_tree().create_timer(seconds).timeout
	if wav_path != "":
		Sfx.save_capture(wav_path)
	Sfx.shutdown()
	get_tree().quit()


func _save_shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("[shot] ", path)
