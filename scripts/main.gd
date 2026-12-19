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
##   --shot-online=<dir>  Screenshots of the online screens with made-up players.

enum Mode { MENU, RACE, RESULTS, ONLINE }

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
var server_url: String = GameConfig.ONLINE_SERVER_URL   ## Relay address; "" hides ONLINE.
var _online: OnlineMenu
## Shares an invite link (swapped out by the autotest).
var _share: Callable = RoomLink.share
var _net: NetSession
var _link: RaceLink                 ## Online race <-> session, while one runs.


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
	# Fullscreen on the web is asked for by the page itself (export_presets.cfg,
	# html/head_include): browsers only allow it from inside the tap's own event
	# handler, and Godot sees the tap a frame later, so its own request made the
	# first tap do nothing. Kept here as a fallback for other hosts.
	_touch.touched.connect(func() -> void: WebShell.request_fullscreen(self))
	_ui.add_child(_touch)
	# Own layer so it covers menus and results too.
	var top := CanvasLayer.new()
	top.layer = 50
	add_child(top)
	_rotate = RotateOverlay.new()
	top.add_child(_rotate)
	_menu = MainMenu.new()
	_ui.add_child(_menu)
	if OS.has_feature("web"):
		# The installed web app caches the game: pick up new deploys, but never mid-race.
		# (After the menu exists: an update found now shows its UPDATE button.)
		JavaScriptBridge.pwa_update_available.connect(_on_web_update)
		if JavaScriptBridge.pwa_needs_update():
			_on_web_update()
		# Look for new deploys every few minutes while the game stays open.
		var poll := Timer.new()
		poll.wait_time = 180.0
		poll.autostart = true
		poll.timeout.connect(WebShell.check_for_update)
		add_child(poll)
	_results = FinishScreen.new()
	_results.visible = false
	_ui.add_child(_results)
	_online = OnlineMenu.new()
	_online.visible = false
	_ui.add_child(_online)
	_net = NetSession.new()
	add_child(_net)
	_wire_online()

	_menu.play_requested.connect(start_race)
	_menu.track_changed.connect(_on_track_changed)
	_menu.sound_toggled.connect(toggle_mute)
	_menu.update_requested.connect(func() -> void:
		if _pwa_update.call() != OK:   # reloads the page on success
			_update_waiting = false
			_menu.show_update(false))
	_results.rematch_requested.connect(func() -> void:
		if _net.code != "":
			_back_to_lobby()
		else:
			start_race(last_humans))
	_results.menu_requested.connect(_back_to_menu)

	var args := OS.get_cmdline_user_args()
	for a in args:
		if a.begins_with("--online-server="):
			server_url = a.substr(16)
	_refresh_online_button()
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
		if a.begins_with("--shot-online="):
			_run_online_screenshots.call_deferred(a.substr(14))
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
	# Opened from an invite link: straight to the join screen.
	var invited := RoomLink.code_from(RoomLink.page_query())
	if invited != "":
		RoomLink.clear_query()
		if server_url != "":
			_open_from_link.call_deferred(invited)


# --------------------------------------------------------------------------
# Flow
# --------------------------------------------------------------------------

func show_menu() -> void:
	mode = Mode.MENU
	_online.visible = false
	_results.visible = false
	_menu.visible = true
	_dim.visible = true
	_hud.visible = false
	_touch.visible = false
	Sfx.silence_engines()
	_new_race(0, laps, true)
	_menu.grab()
	_apply_waiting_update()
	WebShell.check_for_update()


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
	_unlink_race()
	_results.set_online(false)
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
## the menu, so the page never reloads mid-race or while they pick a track; in
## the menu meanwhile, an UPDATE button offers it straight away.
func _on_web_update() -> void:
	_update_waiting = true
	_menu.show_update(true)


func _apply_waiting_update() -> void:
	if not _update_waiting or mode == Mode.ONLINE:
		return
	# Reloads the page on success; if it can't, stay on this build.
	if _pwa_update.call() != OK:
		_update_waiting = false
		_menu.show_update(false)


func _on_touch_mode_started() -> void:
	_rotate.refresh()
	_hud.queue_redraw()
	_menu.apply_touch_mode()
	_results.apply_touch_mode()
	_online.apply_touch_mode()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_mute"):
		toggle_mute()
	elif event.is_action_pressed("back_to_menu") and mode != Mode.MENU:
		_back_to_menu()


## Leaving any screen for the main menu; online, that means leaving the room.
func _back_to_menu() -> void:
	if _net.code != "":
		_net.leave()
	show_menu()


# --------------------------------------------------------------------------
# Online
# --------------------------------------------------------------------------

func _wire_online() -> void:
	_menu.online_requested.connect(_open_online)
	_online.back_pressed.connect(_back_to_menu)
	_online.leave_pressed.connect(_back_to_menu)
	_online.retry_pressed.connect(_open_online)
	_online.update_pressed.connect(func() -> void:
		if OS.has_feature("web"):
			if _pwa_update.call() != OK:
				JavaScriptBridge.eval("location.reload()"))
	_online.create_pressed.connect(func(n: String) -> void:
		if _remember_name(n):
			_online.show_message("Connecting…", false)
			_net.create_room(server_url, n))
	_online.join_pressed.connect(func(n: String, code: String) -> void:
		if not _remember_name(n):
			return
		if code.length() != 4:
			_online.show_message("Enter the 4-letter room code", true)
			return
		_online.show_message("Joining…", false)
		_net.join_room(server_url, code, n))
	_online.settings_changed.connect(func(t: int, l: int, f: int) -> void: _net.send_settings(t, l, f))
	_online.start_pressed.connect(func() -> void: _net.send_start())
	_online.share_pressed.connect(_share_room_link)
	_net.lobby_changed.connect(_on_lobby_changed)
	_net.race_started.connect(_on_online_start)
	_net.race_ended.connect(_on_online_ended)
	_net.refused.connect(_on_net_refused)
	_net.connection_failed.connect(_on_net_failed)
	_net.identity_lost.connect(_on_identity_lost)


func _unlink_race() -> void:
	if _link:
		_link.unlink()
		_link = null


## The host pressed START. Players in the lobby or on the results screen race;
## anyone who joined mid-race isn't on the grid and waits for the next one.
func _on_online_start(start: Dictionary) -> void:
	if mode != Mode.ONLINE and mode != Mode.RESULTS:
		return
	var grid: Array = start.get("grid", [])
	if not grid.any(func(g: Dictionary) -> bool: return g.get("pid") == _net.pid):
		return
	_unlink_race()
	if race:
		race.queue_free()
		remove_child(race)
	mode = Mode.RACE
	_online.visible = false
	_menu.visible = false
	_results.visible = false
	_dim.visible = false
	_hud.visible = true
	_touch.steer_mode = GameSettings.controls
	_touch.visible = true
	get_viewport().gui_release_focus()
	race = RaceScene.instantiate()
	add_child(race)
	move_child(race, 0)
	var t := clampi(int(start["track"]), 0, GameConfig.TRACKS.size() - 1)
	race.setup_online(GameConfig.TRACKS[t], int(start["laps"]), grid, _net.pid, _net.is_host(),
			int(start["seed"]), _touch)
	race.net_rtt_ms = _net.clock.rtt_ms()
	race.start_online(int(start["start_at"]), _net.server_now_ms)
	_link = RaceLink.new(_net, race)
	if demo_humans and race.my_car:
		race.my_car.driver = AIDriver.new(0.97)
	_hud.bind(race)


func _on_online_ended(finishes: Array) -> void:
	if race == null or not race.online or mode != Mode.RACE:
		return
	mode = Mode.RESULTS
	_touch.visible = false
	Sfx.silence_engines()
	_hud.visible = true
	_dim.visible = true
	_results.set_online(true)
	_results.show_results(race.online_results(finishes), race.track.name, race.total_laps)


## We were away too long and came back as a new player: the race we were in
## carries on without us, so stop running our copy of it.
func _on_identity_lost(_old_pid: String) -> void:
	if mode == Mode.RACE and race and race.online:
		_unlink_race()
		_back_to_lobby()


func _back_to_lobby() -> void:
	mode = Mode.ONLINE
	_results.visible = false
	_hud.visible = false
	_touch.visible = false
	_dim.visible = true
	_new_race(0, laps, true)
	_online.visible = true
	_online.show_lobby(_net.code, _net.players, _net.host_pid, _net.pid, _net.settings, _net.phase)


func _refresh_online_button() -> void:
	_menu.set_online_available(server_url != "")


func _open_online() -> void:
	mode = Mode.ONLINE
	_menu.visible = false
	_results.visible = false
	_dim.visible = true
	_online.visible = true
	# After a page reload, go straight back into the room this tab was in.
	var saved := SessionStore.load()
	if not saved.is_empty() and GameSettings.player_name != "" and _net.code == "":
		_online.show_message("Rejoining room %s…" % saved["code"], false)
		_net.join_room(server_url, saved["code"], GameSettings.player_name, saved["pid"], saved["token"])
		return
	_online.show_entry()


## An invite link: the join screen with its code filled in (one tap on JOIN).
func _open_from_link(code: String) -> void:
	_open_online()
	if _net.code == "" and _online._entry.visible:
		_online.show_entry(code)


func _share_room_link() -> void:
	if _net.code == "":
		return
	var url := RoomLink.make(RoomLink.page(), _net.code)
	_online.show_share_note("")
	_share.call(url, RoomLink.message(_net.code), _on_shared.bind(url))


## How SHARE LINK went: the share sheet needs no note; a copy or a failure does.
func _on_shared(how: String, url: String) -> void:
	match how:
		"copied":
			_online.show_share_note("Link copied — paste it in WhatsApp or a message")
		"show":
			_online.show_share_note("Send your friends this link:\n" + url)
		_:
			_online.show_share_note("")


func _remember_name(n: String) -> bool:
	if n == "":
		_online.show_message("Enter a name", true)
		return false
	GameSettings.player_name = n
	GameSettings.save_to()
	return true


func _on_lobby_changed(players: Array, host_pid: String, settings: Dictionary, phase: String) -> void:
	if mode == Mode.ONLINE:
		_online.show_lobby(_net.code, players, host_pid, _net.pid, settings, phase)


func _on_net_refused(reason: String) -> void:
	SessionStore.clear()
	match reason:
		"version":
			_online.show_update_needed()
		"full":
			_online.show_message("Room is full", true)
		"no_room":
			_online.show_message("No room with that code", true)
		"name":
			_online.show_message("Enter a name", true)
		_:
			_online.show_message(OnlineMenu.UNREACHABLE, true)


func _on_net_failed() -> void:
	_online.show_message(OnlineMenu.UNREACHABLE, true)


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
	# ...but the menu offers it, and the button applies it.
	if not _menu._update_btn.visible:
		print("   FAIL: menu doesn't offer the waiting update")
		ok = false
	_menu._update_btn.pressed.emit()
	if calls[0] != 1:
		print("   FAIL: UPDATE button didn't apply the update (calls=%d)" % calls[0])
		ok = false
	calls[0] = 0
	_update_waiting = true
	# The menu says which build this is.
	if not BuildInfo.VERSION in _menu._version.text:
		print("   FAIL: menu doesn't show the version (got '%s')" % _menu._version.text)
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
	if _update_waiting or not _menu.visible or _menu._update_btn.visible:
		print("   FAIL: failed update left the game stuck")
		ok = false
	_pwa_update = JavaScriptBridge.pwa_update
	_update_waiting = false
	print("[autotest] web update path: ", "ok" if ok else "FAIL")
	return ok


## Online races end 2.5 s after every player finishes, or 30 s after the first.
## MENU on the results of an online race leaves the room, so offline play
## afterwards is plain offline play.
func _check_online_results_menu() -> bool:
	var fails: Array[String] = []
	_net.code = "TEST"
	_net._left = false
	mode = Mode.RESULTS
	_results.menu_requested.emit()
	if _net.code != "":
		fails.append("MENU after an online race stayed in the room")
	if mode != Mode.MENU:
		fails.append("MENU after an online race didn't show the menu")
	_net.code = ""
	for f in fails:
		print("[autotest]   FAIL ", f)
	print("[autotest] online results menu: %s" % ("ok" if fails.is_empty() else "FAIL"))
	return fails.is_empty()


func _check_online_end_rule() -> bool:
	var fails: Array[String] = []
	var cases := [[-1.0, -1.0, -1.0], [10.0, -1.0, 40.0], [10.0, 12.0, 14.5], [10.0, 39.0, 40.0]]
	for c in cases:
		var got: float = Race.online_end_time(c[0], c[1])
		if not is_equal_approx(got, c[2]):
			fails.append("first %s, all done %s: end %s (want %s)" % [c[0], c[1], got, c[2]])
	for f in fails:
		print("   FAIL: ", f)
	print("[autotest] online end rule: ", "ok" if fails.is_empty() else "FAIL")
	return fails.is_empty()


## Online menu and lobby screens, and what the game shows for each outcome.
func _check_online_menu() -> bool:
	var fails: Array[String] = []
	var saved_url := server_url
	server_url = ""
	_refresh_online_button()
	if _menu._online_btn.visible:
		fails.append("ONLINE shown with no server address")
	server_url = "ws://test"
	_refresh_online_button()
	if not _menu._online_btn.visible:
		fails.append("ONLINE hidden with a server address")

	_open_online()
	var om := _online
	if mode != Mode.ONLINE or not om.visible or _menu.visible:
		fails.append("ONLINE opens the online screen")
	om._name_edit.text = "ABCDEFGHIJKLMNOP"
	if om._name_edit.max_length != 12:
		fails.append("name field allows %d characters" % om._name_edit.max_length)
	om._code_edit.text = "k1oZ"
	om._on_code_changed(om._code_edit.text)
	if om._code_edit.text != "KZ":
		fails.append("code field kept '%s' (want KZ)" % om._code_edit.text)

	var players := [
		{"pid": "a", "name": "Asaf", "order": 0, "connected": true},
		{"pid": "b", "name": "Dana", "order": 1, "connected": false},
	]
	var st := {"track": 1, "laps": 3, "fill": 0}
	om.show_lobby("K7QX", players, "a", "b", st, "lobby")
	if om._start_btn.visible or om._fill_btn.visible or om._track_btn.visible:
		fails.append("non-host sees host controls")
	om.show_lobby("K7QX", players, "a", "a", st, "lobby")
	if not (om._start_btn.visible and om._fill_btn.visible and om._track_btn.visible and om._laps_btn.visible):
		fails.append("host lacks host controls")
	if om._code_label.text != "K7QX":
		fails.append("room code not shown")
	var fills: Array[int] = []
	var grab_fill := func(_t: int, _l: int, f: int) -> void: fills.append(f)
	om.settings_changed.connect(grab_fill)
	for i in 3:
		om._fill_btn.pressed.emit()
		st["fill"] = fills[-1]
		om.show_lobby("K7QX", players, "a", "a", st, "lobby")
	om.settings_changed.disconnect(grab_fill)
	if fills != [4, 8, 0]:
		fails.append("fill cycles %s (want [4, 8, 0])" % [fills])
	om.show_lobby("K7QX", players, "a", "b", st, "racing")
	if om._status.text != "Race in progress — you're in the next one":
		fails.append("late joiner note: '%s'" % om._status.text)

	_on_net_failed()
	if om._message.text != "Can't reach online races — they may be full for today. Try again later.":
		fails.append("unreachable message: '%s'" % om._message.text)
	for pair in [["full", "Room is full"], ["no_room", "No room with that code"], ["name", "Enter a name"]]:
		_on_net_refused(pair[0])
		if om._message.text != pair[1]:
			fails.append("refused %s shows '%s'" % [pair[0], om._message.text])
	_on_net_refused("version")
	if not om._update_btn.visible or om._message.text != "Update needed":
		fails.append("old version doesn't offer the update")

	# A web update waits while online, and applies back at the main menu.
	var calls := [0]
	_pwa_update = func() -> Error:
		calls[0] += 1
		return OK
	_on_web_update()
	_apply_waiting_update()
	if calls[0] != 0:
		fails.append("update applied while online")
	show_menu()
	if calls[0] != 1:
		fails.append("update not applied after leaving online mode")
	_pwa_update = JavaScriptBridge.pwa_update
	_update_waiting = false
	server_url = saved_url
	_refresh_online_button()
	for f in fails:
		print("   FAIL: ", f)
	print("[autotest] online menu: ", "ok" if fails.is_empty() else "FAIL")
	return fails.is_empty()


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


## Invite links: opening one lands on the join screen with the code filled
## in; SHARE LINK in the lobby hands the link to the share hook.
func _check_room_link() -> bool:
	var fails: Array[String] = []
	var saved_url := server_url
	server_url = "ws://test"
	GameSettings.player_name = "Asaf"
	_open_from_link("KPQX")
	if mode != Mode.ONLINE or not _online.visible or not _online._entry.visible:
		fails.append("link doesn't open the join screen")
	if _online._code_edit.text != "KPQX":
		fails.append("link code not filled in ('%s')" % _online._code_edit.text)
	if _online._name_edit.text != "Asaf":
		fails.append("saved name not filled in")
	var shared: Array = []
	_share = func(url: String, text: String, done: Callable) -> void:
		shared.append([url, text])
		done.call("copied")
	_net.code = "KPQX"
	_online.show_lobby("KPQX", [{"pid": "a", "name": "Asaf", "order": 0, "connected": true}], "a", "a", {"track": 0, "laps": 3, "fill": 0}, "lobby")
	if not _online._share_btn.visible:
		fails.append("no SHARE LINK button in the lobby")
	if not ("?room=KPQX" in _online._link_label.text):
		fails.append("lobby doesn't show the link ('%s')" % _online._link_label.text)
	_online._share_btn.pressed.emit()
	if shared.size() != 1 or not shared[0][0].ends_with("?room=KPQX"):
		fails.append("share got %s" % [shared])
	if not ("copied" in _online._share_note.text.to_lower()):
		fails.append("copy fallback not reported ('%s')" % _online._share_note.text)
	_share = RoomLink.share
	_net.code = ""
	server_url = saved_url
	show_menu()
	for f in fails:
		print("   FAIL: ", f)
	print("[autotest] room link: ", "ok" if fails.is_empty() else "FAIL")
	return fails.is_empty()


## A computer car's nitro gets a quiet whoosh; yours stays full.
func _check_boost_sound() -> bool:
	_new_race(1, 1, false)
	var db := {}
	var grab := func(kind: String, p: AudioStreamPlayer) -> void: db["last"] = p.volume_db
	Sfx.oneshot_played.connect(grab)
	for car in race.cars:
		db.erase("last")
		race._on_car_boosted(car)
		db[car.is_human] = db.get("last", 0.0)
	Sfx.oneshot_played.disconnect(grab)
	var ok: bool = db.get(false, 0.0) <= db.get(true, -80.0) - 9.0
	print("[autotest] boost sound (yours %.1f dB, computer %.1f dB): %s" % [db.get(true, -80.0), db.get(false, 0.0), "ok" if ok else "FAIL"])
	return ok


## One player on the keyboard drives with WASD or the arrows; with two
## players each keeps their own keys.
func _check_solo_keys() -> bool:
	var fails: Array[String] = []
	_new_race(1, 1, false)
	var humans := race.cars.filter(func(c: Car) -> bool: return c.is_human)
	if humans.size() != 1 or not (humans[0].driver as PlayerInput).solo:
		fails.append("1P race: arrows don't drive the player")
	_new_race(2, 1, false)
	humans = race.cars.filter(func(c: Car) -> bool: return c.is_human)
	if humans.size() != 2 or (humans[0].driver as PlayerInput).solo or (humans[1].driver as PlayerInput).solo:
		fails.append("2P race: a player reads the other's keys")
	_unlink_race()
	race.queue_free()
	remove_child(race)
	race = RaceScene.instantiate()
	add_child(race)
	race.setup_online(GameConfig.TRACKS[0], 1, [{"car": 0, "pid": "me", "name": "Me"}], "me", true, 1, _touch)
	if race.my_car == null or not (race.my_car.driver as PlayerInput).solo:
		fails.append("online race: arrows don't drive my car")
	for f in fails:
		print("[autotest]   FAIL ", f)
	print("[autotest] solo keys: ", "ok" if fails.is_empty() else "FAIL")
	return fails.is_empty()


## Items in a real race: crates give items and come back, oil and rockets
## spin cars out, a shield blocks, and online item events go out and come in.
func _check_items() -> bool:
	var fails: Array[String] = []
	var K := ItemIcons.Kind
	var dt := 1.0 / 60.0
	_new_race(1, 1, false)
	race._set_countdown(3.0)
	var w: ItemWorld = race.items
	var t := race.track
	if w.crates.size() != 6:
		fails.append("crates on the track: %d, want 6" % w.crates.size())
	var a := race.cars[0]
	var b := race.cars[1]
	# Puts a car on the centre line at s, as the race would after a step.
	var place := func(c: Car, s: float) -> void:
		c.global_position = t.point_at(s)
		c.rotation = t.tangent_at(s).angle()
		c.track_s = t.wrap_s(s)
		c.track_index = -1
		c.z = t.height_at(s)
		c.ground_h = c.z
	var run := func(frames: int) -> void:
		for k in frames:
			race.race_time += dt
			w.step(dt)
	for c in race.cars:   # park everyone out of the way
		c.global_position = Vector2(-5000, -5000) + Vector2(c.car_index * 100, 0)
	# Pickup.
	a.global_position = w.crates[0]["pos"]
	w.step(dt)
	if a.item == K.NONE:
		fails.append("driving through a crate gives no item")
	if w.crate_ready(0):
		fails.append("a taken crate stays on the track")
	b.global_position = w.crates[0]["pos"]
	w.step(dt)
	if b.item != K.NONE:
		fails.append("a taken crate still gave an item")
	b.global_position = Vector2(-4000, -4000)
	race.race_time += ItemRules.CRATE_RESPAWN + 0.1
	w.step(dt)
	if not w.crate_ready(0):
		fails.append("a taken crate doesn't come back")
	# Oil: dropped behind, spins the next car.
	var s0 := t.length * 0.5
	a.global_position = t.point_at(s0)
	a.rotation = t.tangent_at(s0).angle()
	a.item = K.NONE
	a.give_item(K.OIL)
	a.use_item()
	if w.slicks.size() != 1:
		fails.append("oil drops no slick")
	elif (w.slicks[0]["pos"] as Vector2).distance_to(a.global_position + a.forward() * -30.0) > 15.0:
		fails.append("the slick isn't behind the car")
	else:
		b.global_position = w.slicks[0]["pos"]
		b.velocity = b.forward() * 200.0
		w.step(dt)
		if b.spun_time <= 0.0:
			fails.append("driving over oil doesn't spin the car")
	# A slick on a bridge deck doesn't touch the road underneath.
	race.race_time += ItemRules.OIL_LIFE + 1.0
	w.step(dt)
	b.spun_time = 0.0
	b._immune_time = 0.0
	place.call(b, s0 + 300.0)
	w._add_slick(500, b.global_position, b.z + 40.0)
	w.step(dt)
	if b.spun_time > 0.0:
		fails.append("oil on a deck above spins a car on the road below")
	# Rocket: chases the car ahead and spins it.
	race.race_time += ItemRules.OIL_LIFE + 1.0
	w.step(dt)
	if not w.slicks.is_empty():
		fails.append("oil slicks don't dry up")
	b.spun_time = 0.0
	b._immune_time = 0.0
	place.call(a, s0)
	place.call(b, s0 + 200.0)
	a.progress = 1.0 + s0 / t.length
	b.progress = 1.0 + (s0 + 200.0) / t.length
	a.give_item(K.ROCKET)
	a.use_item()
	if w.rockets.size() != 1 or int(w.rockets[0]["target"]) != b.car_index:
		fails.append("the rocket doesn't chase the car ahead")
	run.call(90)
	if b.spun_time <= 0.0 or not w.rockets.is_empty():
		fails.append("the rocket doesn't hit the car ahead")
	# Shield blocks a rocket.
	b.spun_time = 0.0
	b._immune_time = 0.0
	b.give_item(K.SHIELD)
	b.use_item()
	a.give_item(K.ROCKET)
	a.use_item()
	run.call(90)
	if b.spun_time > 0.0 or b.shield_time > 0.0:
		fails.append("a shield doesn't block a rocket (spun %.2f, shield %.2f)" % [b.spun_time, b.shield_time])
	# The leader's rocket flies down the track and expires.
	b.shield_time = 0.0
	place.call(a, s0 + 600.0)
	a.progress = 1.0 + (s0 + 600.0) / t.length
	a.give_item(K.ROCKET)
	a.use_item()
	run.call(int(ItemRules.ROCKET_LIFE * 60.0) + 10)
	if not w.rockets.is_empty():
		fails.append("a rocket with no target never goes away")
	# A finished car drops its item.
	a.give_item(K.ROCKET)
	race.finish_car(a)
	if a.item != K.NONE:
		fails.append("a finished car keeps its item")

	# Online: our item events go out; others' come in.
	_unlink_race()
	race.queue_free()
	remove_child(race)
	race = RaceScene.instantiate()
	add_child(race)
	race.setup_online(GameConfig.TRACKS[track_index], 2,
			[{"car": 0, "pid": "me", "name": "Me"}, {"car": 1, "pid": "them", "name": "Them"}], "me", true, 1, _touch)
	race._set_countdown(3.0)
	w = race.items
	var sent: Array = []
	race.item_out.connect(func(bytes: PackedByteArray) -> void: sent.append(NetCodec.decode(bytes)))
	var me := race.my_car
	me.global_position = w.crates[2]["pos"]
	w.step(dt)
	if sent.is_empty() or sent[-1].get("event") != NetCodec.ITEM_PICKUP or int(sent[-1].get("a")) != 2:
		fails.append("online: a pickup isn't sent")
	me.item = K.NONE
	me.give_item(K.OIL)
	me.use_item()
	if sent.is_empty() or sent[-1].get("event") != NetCodec.ITEM_OIL:
		fails.append("online: dropping oil isn't sent")
	race.receive(NetCodec.encode_item(NetCodec.ITEM_PICKUP, 1, 4, 0, Vector2.ZERO, 0.0, race.race_ms()))
	if w.crate_ready(4):
		fails.append("online: a crate taken on another device stays")
	race.receive(NetCodec.encode_item(NetCodec.ITEM_OIL, 1, 0, 2049, Vector2(300, 300), 0.0, race.race_ms()))
	if w.slicks.filter(func(o: Dictionary) -> bool: return int(o["id"]) == 2049).is_empty():
		fails.append("online: another device's oil doesn't appear")
	var far := t.point_at(t.length * 0.5)
	race.receive(NetCodec.encode_item(NetCodec.ITEM_ROCKET, 1, 255, 2050, far, t.tangent_at(t.length * 0.5).angle(), race.race_ms()))
	if w.rockets.filter(func(r: Dictionary) -> bool: return int(r["id"]) == 2050).is_empty():
		fails.append("online: another device's rocket doesn't appear")
	race.receive(NetCodec.encode_item(NetCodec.ITEM_HIT, 1, 1, 2050, far, 0.0, race.race_ms()))
	if not w.rockets.filter(func(r: Dictionary) -> bool: return int(r["id"]) == 2050).is_empty():
		fails.append("online: a rocket that hit on another device keeps flying")
	# A remote car is never spun here: its own device decides.
	var them := race.cars[1]
	race.receive(NetCodec.encode_item(NetCodec.ITEM_OIL, 1, 0, 2051, them.global_position, 0.0, race.race_ms()))
	w.step(dt)
	if them.spun_time > 0.0 and them.local == false and sent.filter(func(e: Dictionary) -> bool: return e.get("event") == NetCodec.ITEM_HIT).size() > 0:
		fails.append("online: this device decided a hit on someone else's car")
	# Our car on oil: hit decided here and sent.
	me.global_position = Vector2(300, 300)
	w.step(dt)
	if me.spun_time <= 0.0 or sent.is_empty() or sent[-1].get("event") != NetCodec.ITEM_HIT:
		fails.append("online: our car hit by oil isn't spun or isn't sent")
	for f in fails:
		print("[autotest]   FAIL ", f)
	print("[autotest] items: ", "ok" if fails.is_empty() else "FAIL")
	return fails.is_empty()


## Computer drivers use items sensibly: a rocket at a car ahead, oil with a
## car close behind, a shield against an incoming rocket, nitro when out.
func _check_ai_items() -> bool:
	var fails: Array[String] = []
	var K := ItemIcons.Kind
	var dt := 1.0 / 60.0
	_new_race(0, 1, false)
	race._set_countdown(3.0)
	var t := race.track
	var s0 := t.length * 0.5
	var cars := race.cars
	for c in cars:
		c.global_position = Vector2(-5000, -5000) + Vector2(c.car_index * 100, 0)
		c.progress = 0.0
	var me := cars[0]
	var ai: AIDriver = me.driver
	me.global_position = t.point_at(s0)
	me.rotation = t.tangent_at(s0).angle()
	me.progress = 1.0 + s0 / t.length
	var fires := func(seconds: float) -> bool:
		for k in int(seconds * 60.0):
			ai.update(me, race, dt)
			if me.in_fire:
				return true
		return false
	var reset := func(kind: int) -> void:
		me.item = K.NONE
		me.give_item(kind)
		me.in_fire = false
		ai.update(me, race, dt)
	# Rocket: holds it with nobody ahead, fires with a car just ahead.
	reset.call(K.ROCKET)
	if fires.call(1.5):
		fails.append("fired a rocket with nobody to hit")
	cars[1].progress = me.progress + 250.0 / t.length
	if not fires.call(1.5):
		fails.append("kept a rocket with a car 250 px ahead")
	cars[1].progress = 0.0
	# Oil: drops it with a car right behind.
	reset.call(K.OIL)
	if fires.call(1.0):
		fails.append("dropped oil with nobody behind")
	cars[2].progress = me.progress - 80.0 / t.length
	if not fires.call(1.5):
		fails.append("kept oil with a car right behind")
	cars[2].progress = 0.0
	# Shield: up when a rocket is coming.
	reset.call(K.SHIELD)
	if fires.call(1.0):
		fails.append("raised a shield with no rocket coming")
	race.items.rockets.append({"id": 9, "car": 3, "target": me.car_index, "pos": me.global_position - me.forward() * 150.0,
		"angle": me.rotation, "s_index": -1, "s": s0 - 150.0, "until": race.race_time + 3.0, "puff": 0.0})
	if not fires.call(1.0):
		fails.append("no shield against an incoming rocket")
	race.items.rockets.clear()
	# Nitro refill when the pips are gone.
	reset.call(K.NITRO)
	me.nitro_pips = me.nitro_max_pips
	if fires.call(1.0):
		fails.append("used a nitro refill with full pips")
	me.nitro_pips = 0
	if not fires.call(1.5):
		fails.append("kept a nitro refill with no pips left")
	# Nothing is held forever.
	reset.call(K.OIL)
	if not fires.call(20.0):
		fails.append("held an item for 20 s")
	for f in fails:
		print("[autotest]   FAIL ", f)
	print("[autotest] computer items: ", "ok" if fails.is_empty() else "FAIL")
	return fails.is_empty()


func _run_autotest() -> void:
	var ok := _check_web_update_path()
	ok = _check_online_roster() and ok
	ok = _check_online_menu() and ok
	ok = _check_online_end_rule() and ok
	ok = _check_online_results_menu() and ok
	ok = _check_solo_keys() and ok
	ok = _check_boost_sound() and ok
	ok = _check_room_link() and ok
	ok = _check_items() and ok
	ok = _check_ai_items() and ok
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
		var st: Dictionary = race.items.stats
		print("   items: %d pickups, %d rockets, %d slicks, %d spin-outs, %d blocked" % [
			st["pickups"], st["rockets"], st["slicks"], st["spins"], st["blocks"]])
		if st["pickups"] < 4 or st["rockets"] + st["slicks"] == 0:
			print("   FAIL: computer cars hardly used items")
			ok = false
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


func _run_online_screenshots(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	Sfx.set_muted(true)
	server_url = "ws://example"
	_refresh_online_button()
	show_menu()
	await get_tree().create_timer(1.5).timeout
	await _save_shot(dir + "/online_menu.png")
	_open_online()
	_online._name_edit.text = "Asaf"
	await get_tree().create_timer(0.5).timeout
	await _save_shot(dir + "/online_entry.png")
	var players := []
	for n in ["Asaf", "Dana", "Omer", "Noa", "Itai", "Maya", "Yoav", "Tamar", "Ronen", "Shira"]:
		players.append({"pid": n, "name": n, "order": players.size(), "connected": n != "Noa"})
	_online.show_lobby("K7QX", players, "Asaf", "Asaf", {"track": 2, "laps": 5, "fill": 8}, "lobby")
	await get_tree().create_timer(0.5).timeout
	await _save_shot(dir + "/online_lobby_host.png")
	_online.show_lobby("K7QX", players, "Asaf", "Dana", {"track": 2, "laps": 5, "fill": 8}, "lobby")
	await get_tree().create_timer(0.5).timeout
	await _save_shot(dir + "/online_lobby_guest.png")
	_on_net_failed()
	await get_tree().create_timer(0.5).timeout
	await _save_shot(dir + "/online_unreachable.png")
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
