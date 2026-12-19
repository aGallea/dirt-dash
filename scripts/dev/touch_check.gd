extends SceneTree
## Dev check: touch steering math and touch controls.
## Run: godot --headless --path . -s res://scripts/dev/touch_check.gd

var _fails := 0
var _count := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	_steer_math()
	_layout_math()
	# A runtime error aborts a section silently, so each one must report back.
	check(await _controls() == true, "controls section ran to the end")
	check(_settings() == true, "settings section ran to the end")
	check(await _driving() == true, "driving section ran to the end")
	check(await _menu() == true, "menu section ran to the end")
	check(_web_app() == true, "web app section ran to the end")
	check(await _keypad() == true, "keypad section ran to the end")
	print("[touch_check] %d checks, %d failed" % [_count, _fails])
	print("[touch_check] ", "PASS" if _fails == 0 else "FAIL")
	quit(0 if _fails == 0 else 1)


func check(ok: bool, what: String) -> void:
	_count += 1
	if not ok:
		_fails += 1
		print("[touch_check] FAILED: ", what)


func _steer_math() -> void:
	check(is_equal_approx(TouchSteer.wheel_steer(0.0), 0.0), "wheel centre")
	check(is_equal_approx(TouchSteer.wheel_steer(deg_to_rad(60)), 0.5), "wheel half right")
	check(is_equal_approx(TouchSteer.wheel_steer(deg_to_rad(-300)), -1.0), "wheel clamps")
	# Wheel by sliding the thumb sideways.
	var full := TouchSteer.SLIDE_RANGE
	check(TouchSteer.slide_steer(0.0) == 0.0, "slide: no slide, no steer")
	check(TouchSteer.slide_steer(TouchSteer.SLIDE_DEAD_ZONE * 0.5) == 0.0, "slide: tiny wobble ignored")
	check(is_equal_approx(TouchSteer.slide_steer(full), 1.0), "slide: full range = full right")
	check(is_equal_approx(TouchSteer.slide_steer(-full * 3.0), -1.0), "slide: clamps at full left")
	# A phone shows the 720-px-tall game about 6.5 cm tall: ~110 canvas px per cm.
	check(full >= 270.0, "slide: full lock needs about 2.5 cm of thumb (%.0f px)" % full)
	var half := TouchSteer.slide_steer(full * 0.5)
	check(half > 0.12 and half < 0.3, "slide: gentle near the middle (half slide = %.2f)" % half)
	check(TouchSteer.slide_steer(full * 0.25) < 0.08, "slide: small corrections stay small (quarter = %.2f)" % TouchSteer.slide_steer(full * 0.25))
	check(TouchSteer.slide_steer(full * 0.6) > half, "slide: more slide, more steer")
	check(TouchSteer.stick_steer(Vector2.from_angle(deg_to_rad(15)), 0.0) > 0.95, "stick: full lock by ~15 deg off (small corrections settle fast)")
	var s5 := TouchSteer.stick_steer(Vector2.from_angle(deg_to_rad(5)), 0.0)
	check(s5 > 0.25 and s5 < 0.45, "stick: 5 deg off steers gently (got %.2f)" % s5)
	check(TouchSteer.stick_steer(Vector2(0.1, 0.1), 0.0) == 0.0, "stick dead zone")
	check(is_equal_approx(TouchSteer.stick_steer(Vector2(1, 0), 0.0), 0.0), "stick ahead")
	check(TouchSteer.stick_steer(Vector2(0, 1), 0.0) > 0.99, "stick screen-down from heading right = turn right")
	check(TouchSteer.stick_steer(Vector2(0, -1), 0.0) < -0.99, "stick screen-up = turn left")
	check(TouchSteer.stick_steer(Vector2(1, 0), PI / 2) < -0.99, "car facing down, stick right = turn left")
	check(TouchSteer.stick_steer(Vector2(-1, 0.01), 0.0, -1.0) < -0.99, "behind: keeps previous side (left)")
	check(TouchSteer.stick_steer(Vector2(-1, -0.01), 0.0, 1.0) > 0.99, "behind: keeps previous side (right)")


func _layout_math() -> void:
	var phone := Rect2(0, 0, 1560, 720)
	check(UIStyle.center_in(phone, Vector2(440, 500)) == Vector2(560, 110), "centre in phone-wide rect")
	check(UIStyle.center_in(Rect2(0, 0, 1280, 720), Vector2(440, 500)) == Vector2(420, 110), "centre in 16:9 rect")
	check(UIStyle.center_in(Rect2(-140, 0, 1560, 720), Vector2(0, 0)) == Vector2(640, 360), "centre honours rect origin")


# --------------------------------------------------------------------------
# TouchControls: synthetic touches in canvas coordinates.
# --------------------------------------------------------------------------

func _touch(tc: Control, idx: int, pos: Vector2, pressed: bool) -> void:
	var e := InputEventScreenTouch.new()
	e.index = idx
	e.position = pos
	e.pressed = pressed
	tc._input(e)


func _drag(tc: Control, idx: int, pos: Vector2) -> void:
	var e := InputEventScreenDrag.new()
	e.index = idx
	e.position = pos
	tc._input(e)


func _controls() -> bool:
	TouchControls.touch_mode = false
	var tc := TouchControls.new()
	root.add_child(tc)
	await process_frame
	var r: Dictionary = tc.layout_rects(UIStyle.visible_rect(tc))
	for key in ["steer", "gas", "brake", "nitro", "fire", "menu", "mute"]:
		check(r.has(key) and r[key] is Rect2, "layout has " + key)
	var view := UIStyle.visible_rect(tc)
	var game := Rect2(UIStyle.center_in(view, UIStyle.BASE_SIZE), UIStyle.BASE_SIZE)
	_cross(tc)

	# First touch anywhere turns touch mode on (even on the track area).
	_touch(tc, 0, game.get_center(), true)
	_touch(tc, 0, game.get_center(), false)
	check(TouchControls.touch_mode, "first touch enables touch mode")
	check(tc.throttle == 0.0 and not tc.nitro, "track-area touch drives nothing")

	# GAS keeps its finger even when the thumb slides off it.
	var gas: Rect2 = r["gas"]
	_touch(tc, 1, gas.get_center(), true)
	check(tc.throttle == 1.0, "gas pressed")
	_drag(tc, 1, game.get_center())
	check(tc.throttle == 1.0, "gas held after sliding off")
	_touch(tc, 1, game.get_center(), false)
	check(tc.throttle == 0.0, "gas released")

	# GAS + BRAKE together cancel.
	_touch(tc, 1, gas.get_center(), true)
	_touch(tc, 2, (r["brake"] as Rect2).get_center(), true)
	check(tc.throttle == 0.0, "gas + brake = 0")
	_touch(tc, 1, gas.get_center(), false)
	check(tc.throttle == -1.0, "brake alone = reverse")
	_touch(tc, 2, (r["brake"] as Rect2).get_center(), false)

	# NITRO while holding GAS.
	_touch(tc, 1, gas.get_center(), true)
	_touch(tc, 3, (r["nitro"] as Rect2).get_center(), true)
	check(tc.nitro and tc.throttle == 1.0, "nitro + gas together")
	# Losing focus releases everything.
	tc.release_all()
	check(tc.throttle == 0.0 and not tc.nitro, "release_all clears gas and nitro")
	_touch(tc, 1, gas.get_center(), false)
	_touch(tc, 3, (r["nitro"] as Rect2).get_center(), false)
	tc._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_touch(tc, 1, gas.get_center(), true)
	tc._notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	check(tc.throttle == 0.0, "focus out releases gas")
	_touch(tc, 1, gas.get_center(), false)

	# Wheel: slide the thumb sideways from wherever it lands.
	tc.steer_mode = "wheel"
	var steer: Rect2 = r["steer"]
	var c := steer.get_center()
	var full := TouchSteer.SLIDE_RANGE
	var start := c + Vector2(-20, 30)   # off-centre: the landing spot is "straight"
	_touch(tc, 4, start, true)
	check(tc.wheel_swept == 0.0 and tc.steering_held, "wheel held, straight where the thumb lands")
	_drag(tc, 4, start + Vector2(full, 0))
	check(is_equal_approx(TouchSteer.wheel_steer(tc.wheel_swept), 1.0), "slide right full range = full right (got %.2f)" % TouchSteer.wheel_steer(tc.wheel_swept))
	_drag(tc, 4, start + Vector2(0, 80))
	check(absf(tc.wheel_swept) < 0.001, "sliding up/down doesn't steer")
	_drag(tc, 4, start + Vector2(-full * 0.5, 0))
	var left_half := TouchSteer.wheel_steer(tc.wheel_swept)
	check(is_equal_approx(left_half, -TouchSteer.slide_steer(full * 0.5)), "half slide left = gentle left (got %.2f)" % left_half)
	# Past full lock, coming back answers at once (no dead travel).
	_drag(tc, 4, start + Vector2(full * 2.0, 0))
	_drag(tc, 4, start + Vector2(full * 1.5, 0))
	var back := TouchSteer.wheel_steer(tc.wheel_swept)
	check(back < 0.99 and is_equal_approx(back, TouchSteer.slide_steer(full * 0.5)), "coming back from past full lock steers less at once (got %.2f)" % back)
	_touch(tc, 4, start, false)
	check(tc.wheel_swept == 0.0 and not tc.steering_held, "wheel springs back on release")

	# Stick floats: it centres wherever the thumb lands, so there is no
	# middle to find.
	tc.steer_mode = "stick"
	var rad := steer.size.x * 0.5
	var land := c + Vector2(-30, 25)
	_touch(tc, 5, land, true)
	check(tc.steering_held and tc.stick == Vector2.ZERO, "stick: landing off-centre doesn't steer (got %s)" % tc.stick)
	check(tc.stick_origin == land, "stick: drawn under the thumb")
	_drag(tc, 5, land + Vector2(rad * 0.5, 0))
	check(absf(tc.stick.x - 0.5) < 0.01, "stick: half push right (got %s)" % tc.stick)
	# Pushing past the edge drags the stick along...
	_drag(tc, 5, land + Vector2(rad * 3.0, 0))
	check(absf(tc.stick.x - 1.0) < 0.01, "stick: full right (got %s)" % tc.stick)
	# ...so moving back points the other way at once.
	_drag(tc, 5, land + Vector2(rad * 1.5, 0))
	check(absf(tc.stick.x + 0.5) < 0.01, "stick follows the thumb: coming back points left at once (got %s)" % tc.stick)
	_touch(tc, 5, land, false)
	check(tc.stick == Vector2.ZERO and not tc.steering_held, "stick re-centres on release")
	# Anywhere on the left side of the screen grabs the stick.
	var anywhere := Vector2(view.position.x + view.size.x * 0.3, view.position.y + view.size.y * 0.35)
	_touch(tc, 5, anywhere, true)
	check(tc.steering_held and tc.stick_origin == anywhere, "stick: thumb can land anywhere on the left")
	_touch(tc, 5, anywhere, false)
	# ...but not the menu buttons, and not the right-hand pedals.
	var menus := [0]
	tc.menu_pressed.connect(func() -> void: menus[0] += 1)
	_touch(tc, 5, (r["menu"] as Rect2).get_center(), true)
	check(menus[0] == 1 and not tc.steering_held, "menu button still works")
	_touch(tc, 5, (r["menu"] as Rect2).get_center(), false)
	_touch(tc, 5, gas.get_center(), true)
	check(not tc.steering_held and tc.throttle == 1.0, "right side is still the pedals")
	_touch(tc, 5, gas.get_center(), false)

	# Phones start in touch mode; the first touch must still be reported (fullscreen).
	var tc2 := TouchControls.new()
	root.add_child(tc2)
	var firsts := [0]
	tc2.first_touch.connect(func() -> void: firsts[0] += 1)
	TouchControls.touch_mode = true
	TouchControls.reset_first_touch()
	_touch(tc2, 0, game.get_center(), true)
	_touch(tc2, 0, game.get_center(), false)
	_touch(tc2, 0, game.get_center(), true)
	check(firsts[0] == 1, "first_touch fires once even when touch mode was already on (got %d)" % firsts[0])
	# Every tap is a chance to get back to fullscreen (if it was refused or left).
	var taps := [0]
	tc2.touched.connect(func() -> void: taps[0] += 1)
	tc2.visible = false   # also from menus, where the controls are hidden
	_touch(tc2, 0, game.get_center(), false)
	_touch(tc2, 0, game.get_center(), true)
	_touch(tc2, 0, game.get_center(), false)
	_touch(tc2, 1, game.get_center(), true)
	check(taps[0] == 2, "every tap reports touched, even with controls hidden (got %d)" % taps[0])
	tc2.queue_free()

	# Hidden (menus): touches don't drive.
	tc.visible = false
	_touch(tc, 6, gas.get_center(), true)
	check(tc.throttle == 0.0, "hidden controls ignore touches")
	_touch(tc, 6, gas.get_center(), false)
	tc.queue_free()
	return true


func _settings() -> bool:
	var path := "user://touch_check_settings.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	GameSettings.controls = "wheel"
	GameSettings.muted = false
	GameSettings.load_from(path)
	check(GameSettings.controls == "wheel" and not GameSettings.muted, "missing settings file keeps defaults")
	GameSettings.controls = "stick"
	GameSettings.muted = true
	GameSettings.save_to(path)
	GameSettings.controls = "wheel"
	GameSettings.muted = false
	GameSettings.load_from(path)
	check(GameSettings.controls == "stick" and GameSettings.muted, "settings round-trip")
	GameSettings.controls = "wheel"
	GameSettings.save_to(path)
	GameSettings.controls = "stick"
	GameSettings.load_from(path)
	check(GameSettings.controls == "wheel", "choosing the wheel again is remembered")
	# Saves from before point-to-go made "wheel" the stored default: start them on the stick.
	var old_cfg := ConfigFile.new()
	old_cfg.set_value("settings", "controls", "wheel")
	old_cfg.save(path)
	GameSettings.load_from(path)
	check(GameSettings.controls == "stick", "old saved wheel moves to the new stick default (got %s)" % GameSettings.controls)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	GameSettings.controls = "wheel"
	GameSettings.muted = false
	return true


func _driving() -> bool:
	InputSetup.setup()
	var tc := TouchControls.new()
	root.add_child(tc)
	await process_frame
	var r: Dictionary = tc.layout_rects(UIStyle.visible_rect(tc))
	var car := Car.new()
	var pi := PlayerInput.new(1, tc)

	# Touchscreen laptop: touch GAS + keyboard steering in the same race.
	_touch(tc, 1, (r["gas"] as Rect2).get_center(), true)
	Input.action_press("p1_left")
	pi.update(car, null, 0.016)
	check(car.in_throttle == 1.0, "touch gas drives (got %s)" % car.in_throttle)
	check(car.in_steer == -1.0, "keyboard steering still works with touch (got %s)" % car.in_steer)
	Input.action_release("p1_left")

	tc.steer_mode = "wheel"
	car.in_steer = 0.0
	tc.wheel_swept = deg_to_rad(60.0)
	pi.update(car, null, 0.016)
	check(car.in_steer > 0.0 and car.in_steer < 0.2, "wheel steering eases in, no snap (one frame: %.2f)" % car.in_steer)
	for i in 30:
		pi.update(car, null, 0.016)
	check(is_equal_approx(car.in_steer, 0.5), "wheel 60 deg settles at half right (got %s)" % car.in_steer)
	tc.wheel_swept = TouchSteer.WHEEL_MAX
	for i in 6:
		pi.update(car, null, 0.016)
	check(car.in_steer > 0.75, "but full lock arrives within 0.1 s (got %.2f)" % car.in_steer)
	tc.wheel_swept = 0.0
	for i in 6:
		pi.update(car, null, 0.016)
	check(car.in_steer < 0.05, "letting go straightens within 0.1 s (got %.2f)" % car.in_steer)

	tc.steer_mode = "stick"
	tc.wheel_swept = 0.0
	tc.stick = Vector2(0, 1)
	car.rotation = 0.0
	pi.update(car, null, 0.016)
	check(car.in_steer > 0.99, "stick down while heading right = turn right (got %s)" % car.in_steer)

	_touch(tc, 3, (r["nitro"] as Rect2).get_center(), true)
	pi.update(car, null, 0.016)
	check(car.in_nitro, "touch nitro")
	# FIRE: the button uses the held item, and shows it.
	car.give_item(ItemIcons.Kind.ROCKET)
	pi.update(car, null, 0.016)
	check(tc.item_kind == ItemIcons.Kind.ROCKET, "the FIRE button shows the held item")
	check(not car.in_fire, "FIRE not pressed yet")
	_touch(tc, 4, (r["fire"] as Rect2).get_center(), true)
	pi.update(car, null, 0.016)
	check(tc.fire and car.in_fire, "touch FIRE")
	_touch(tc, 4, (r["fire"] as Rect2).get_center(), false)
	pi.update(car, null, 0.016)
	check(not car.in_fire, "FIRE released")
	Input.action_press("p1_fire")
	pi.update(car, null, 0.016)
	check(car.in_fire, "keyboard FIRE (E) for player 1")
	Input.action_release("p1_fire")
	car.item = ItemIcons.Kind.NONE
	pi.update(car, null, 0.016)
	check(tc.item_kind == ItemIcons.Kind.NONE, "the FIRE button empties when the item is used")
	tc.release_all()
	pi.update(car, null, 0.016)
	check(car.in_throttle == 0.0 and not car.in_nitro and car.in_steer == 0.0, "all released")

	# Player 2 never reads touch.
	var p2 := PlayerInput.new(2)
	var car2 := Car.new()
	p2.update(car2, null, 0.016)
	check(car2.in_throttle == 0.0, "P2 unaffected")

	# One player: the arrow keys (and Enter / right Shift) drive too.
	var solo := PlayerInput.new(1, null, true)
	var car3 := Car.new()
	Input.action_press("p2_up")
	Input.action_press("p2_left")
	Input.action_press("p2_nitro")
	Input.action_press("p2_fire")
	solo.update(car3, null, 0.016)
	check(car3.in_throttle == 1.0 and car3.in_steer == -1.0 and car3.in_nitro, "1 player: arrow keys drive")
	check(car3.in_fire, "1 player: player 2's FIRE key works too")
	# Two players: the arrows stay player 2's.
	var p1_two := PlayerInput.new(1, null)
	car.in_throttle = 0.0
	p1_two.update(car, null, 0.016)
	check(car.in_throttle == 0.0 and car.in_steer == 0.0 and not car.in_nitro, "2 players: arrows don't move player 1")
	Input.action_press("p1_up")
	solo.update(car3, null, 0.016)
	check(car3.in_throttle == 1.0, "1 player: W and Up together still full throttle")
	check(not car.in_fire, "2 players: player 2's FIRE doesn't fire player 1's item")
	for a in ["p1_up", "p2_up", "p2_left", "p2_nitro", "p2_fire"]:
		Input.action_release(a)

	car.free()
	car2.free()
	car3.free()
	tc.queue_free()
	return true


func _menu() -> bool:
	var saved := GameSettings.controls
	GameSettings.controls = "wheel"
	var menu := MainMenu.new()
	root.add_child(menu)
	await process_frame
	await process_frame
	check(menu._controls_btn.text == "CONTROLS:  WHEEL  >", "controls row shows wheel (got '%s')" % menu._controls_btn.text)
	check(not "▸" in menu._track_btn.text, "no glyphs the web font lacks")
	check(menu._play2.visible, "2P shown on desktop")
	menu.apply_touch_mode()
	check(not menu._play2.visible, "2P hidden in touch mode")
	check(menu._play1.custom_minimum_size.y >= 56.0, "touch buttons are tall")
	check("GAS" in menu._help.text, "touch help text")
	check("slide" in menu._help.text, "wheel help says slide")
	menu._controls_btn.pressed.emit()
	check(GameSettings.controls == "stick" and menu._controls_btn.text == "CONTROLS:  STICK  >", "controls cycle to stick")
	check("push" in menu._help.text, "stick help says push where you want to go (got '%s')" % menu._help.text)
	menu._controls_btn.pressed.emit()
	check(GameSettings.controls == "wheel", "controls cycle back to wheel")
	check(not menu._ios_hint.visible, "no iPhone hint off iOS")
	# The panel hides the track behind it, so it shows a map of the pick.
	check(menu._thumb.track != null and menu._thumb.track.name == menu.track_names[menu.track_index], "menu shows a map of the chosen track")
	menu._track_btn.pressed.emit()
	check(menu._thumb.track.name == menu.track_names[1], "the map follows the track button (got %s)" % menu._thumb.track.name)
	check(menu._thumb.size.x >= 300.0 and menu._thumb.size.y >= 160.0, "the map is big enough to read (%s)" % menu._thumb.size)
	# Tallest case (touch buttons, ONLINE shown) still fits on the screen.
	menu.set_online_available(true)
	await process_frame
	await process_frame
	# The game's base screen (stretch "expand" only ever adds width to it).
	var screen := Rect2(0, 0, ProjectSettings.get_setting("display/window/size/viewport_width"),
			ProjectSettings.get_setting("display/window/size/viewport_height"))
	var box := Rect2(UIStyle.center_in(screen, menu._panel.size), menu._panel.size)
	check(screen.encloses(box), "touch menu fits on screen (%s in %s)" % [box, screen])
	GameSettings.controls = saved
	GameSettings.save_to()
	menu.queue_free()
	var fin := FinishScreen.new()
	root.add_child(fin)
	await process_frame
	fin.apply_touch_mode()
	check(fin._rematch.custom_minimum_size.y >= 56.0, "results buttons tall in touch mode")
	fin.queue_free()
	return true


func _web_app() -> bool:
	check(RotateOverlay.should_show(Rect2(0, 0, 720, 1280), true), "portrait phone shows rotate prompt")
	check(not RotateOverlay.should_show(Rect2(0, 0, 1560, 720), true), "landscape phone: no prompt")
	check(not RotateOverlay.should_show(Rect2(0, 0, 720, 1280), false), "tall desktop window without touch: no prompt")
	# The card names the device and tells how to get past a rotation lock.
	var phone_txt := RotateOverlay.message(false)
	var tablet_txt := RotateOverlay.message(true)
	check(phone_txt[0] == "Turn your phone sideways", "phone card names a phone (got %s)" % phone_txt[0])
	check(tablet_txt[0] == "Turn your tablet sideways", "tablet card names a tablet (got %s)" % tablet_txt[0])
	check(tablet_txt[1].contains("rotation lock") and phone_txt[1].contains("rotation lock"),
		"the card says what to do when the screen won't turn")
	check(not WebShell.is_tablet(), "not a tablet outside a browser")
	var ov := RotateOverlay.new()
	root.add_child(ov)
	ov.set_shown(true)
	check(ov.visible and ov.mouse_filter == Control.MOUSE_FILTER_STOP, "shown overlay blocks taps to the menu below")
	ov.set_shown(false)
	check(not ov.visible and ov.mouse_filter == Control.MOUSE_FILTER_IGNORE, "hidden overlay lets taps through")
	ov.queue_free()
	var cfg := ConfigFile.new()
	check(cfg.load("res://export_presets.cfg") == OK, "export presets load")
	var o := "preset.0.options"
	check(cfg.get_value(o, "progressive_web_app/enabled", false) == true, "PWA enabled")
	check(cfg.get_value(o, "progressive_web_app/display", -1) == 0, "PWA display fullscreen")
	check(cfg.get_value(o, "progressive_web_app/orientation", -1) == 1, "PWA orientation landscape")
	for key in ["icon_144x144", "icon_180x180", "icon_512x512"]:
		var path: String = cfg.get_value(o, "progressive_web_app/" + key, "")
		check(path != "" and FileAccess.file_exists(path), "PWA %s exists (%s)" % [key, path])
	check(ProjectSettings.get_setting("application/config/icon", "") == "res://icons/icon_512.png", "project icon (iPhone home screen) is the game icon")
	# Phones redraw at 90/120 Hz: without smoothing, 60 Hz physics made cars
	# move, move, stop (visible stutter).
	check(ProjectSettings.get_setting("physics/common/physics_interpolation", false) == true, "cars drawn smoothed between physics steps")
	check(ProjectSettings.get_setting("physics/common/physics_jitter_fix", 0.5) == 0.0, "no jitter fix fighting the smoothing")
	check(not WebShell.is_standalone(), "not standalone off the web")
	WebShell.request_fullscreen(root)   # no-op off the web; must not error
	return true


## Phones: the browser keyboard can't open over the game, so name and room
## code are typed on an in-game keypad.
func _keypad() -> bool:
	var edit := LineEdit.new()
	edit.max_length = 4
	root.add_child(edit)
	var changes: Array[String] = []
	edit.text_changed.connect(func(t: String) -> void: changes.append(t))
	var pad := KeyPad.new()
	root.add_child(pad)
	await process_frame
	check(not pad.visible, "keypad starts hidden")
	pad.open(edit, "Your name")
	check(pad.visible and pad.mouse_filter == Control.MOUSE_FILTER_STOP, "open keypad shows and blocks taps below")
	pad.press("A")
	check(edit.text == "A", "first letter is a capital (got '%s')" % edit.text)
	pad.press("B")
	check(edit.text == "Ab", "then lower case (got '%s')" % edit.text)
	pad.press("SHIFT")
	pad.press("C")
	check(edit.text == "AbC", "shift gives one capital (got '%s')" % edit.text)
	pad.press("D")
	pad.press("E")
	check(edit.text == "AbCd", "stops at the field's max length (got '%s')" % edit.text)
	check(changes.size() > 0 and changes[-1] == edit.text, "edits report text_changed")
	pad.press("BACK")
	check(edit.text == "AbC" and edit.caret_column == 3, "backspace removes the last letter")
	pad.press("SPACE")
	check(edit.text == "AbC ", "space types a space")
	check(pad.preview_text().begins_with("AbC "), "keypad shows what is typed (got '%s')" % pad.preview_text())
	pad.press("DONE")
	check(not pad.visible and pad.mouse_filter == Control.MOUSE_FILTER_IGNORE, "DONE closes the keypad")

	edit.text = ""
	pad.open(edit, "Room code", "ABC")
	pad.press("A")
	pad.press("Z")
	pad.press("7")
	pad.press("SPACE")
	pad.press("C")
	check(edit.text == "AC", "code keypad types only allowed letters (got '%s')" % edit.text)
	check(not pad.key_enabled("Z") and pad.key_enabled("B"), "letters a code can't hold are greyed out")
	pad.press("DONE")
	pad.queue_free()
	edit.queue_free()

	# The online menu opens the keypad when a field is tapped in touch mode.
	var menu := OnlineMenu.new()
	root.add_child(menu)
	await process_frame
	menu.apply_touch_mode()
	check(not menu._name_edit.virtual_keyboard_enabled, "touch mode: no browser keyboard request")
	var tap := InputEventMouseButton.new()
	tap.button_index = MOUSE_BUTTON_LEFT
	tap.pressed = true
	menu._name_edit.gui_input.emit(tap)
	# Opening on touch-down would let the same tap land on the key that
	# appears under the finger.
	check(not menu._keypad.visible, "keypad waits for the finger to lift")
	tap.pressed = false
	menu._name_edit.gui_input.emit(tap)
	check(menu._keypad.visible and menu._keypad.target == menu._name_edit, "tapping the name opens the keypad")
	menu._keypad.press("DONE")
	menu._code_edit.gui_input.emit(tap)
	check(menu._keypad.visible and menu._keypad.target == menu._code_edit, "tapping the code opens the keypad")
	menu._keypad.press("X")
	check(menu._code_edit.text == "X", "code typed on the keypad")
	check(not menu._keypad.key_enabled("I"), "code keypad greys out letters codes never use")
	menu._keypad.press("DONE")
	menu.queue_free()
	return true


## Right thumb: the four buttons sit in a cross like a gamepad's face buttons,
## FIRE on top, BRAKE left, NITRO right, GAS at the bottom.
func _cross(tc: TouchControls) -> void:
	for view: Rect2 in [Rect2(0, 0, 1280, 720), Rect2(0, 0, 1560, 720), Rect2(0, 0, 1280, 960)]:
		var r: Dictionary = tc.layout_rects(view)
		var c := {}
		for k in ["gas", "brake", "nitro", "fire"]:
			c[k] = (r[k] as Rect2).get_center()
			check(view.encloses(r[k]), "%s on screen in %s" % [k, view.size])
			check(r[k].position.x > view.position.x + view.size.x * 0.4, "%s clear of the steering half" % k)
		var mid: Vector2 = (c["gas"] + c["fire"]) * 0.5
		check(absf(c["fire"].x - mid.x) < 2.0 and c["fire"].y < mid.y, "FIRE on top (%s)" % view.size)
		check(absf(c["gas"].x - mid.x) < 2.0 and c["gas"].y > mid.y, "GAS at the bottom (%s)" % view.size)
		check(absf(c["brake"].y - mid.y) < 2.0 and c["brake"].x < mid.x, "BRAKE on the left (%s)" % view.size)
		check(absf(c["nitro"].y - mid.y) < 2.0 and c["nitro"].x > mid.x, "NITRO on the right (%s)" % view.size)
		# Every point of a button's circle picks that button, and only it.
		for k in c:
			var rad: float = (r[k] as Rect2).size.x * 0.5
			for i in 16:
				var p: Vector2 = c[k] + Vector2.from_angle(TAU * i / 16.0) * rad * 0.95
				check(tc.button_at(p, r) == k, "edge of %s picks %s (got %s)" % [k, k, tc.button_at(p, r)])
		check(tc.button_at(mid, r) == "", "the middle of the cross picks nothing")
