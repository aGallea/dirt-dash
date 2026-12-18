class_name TouchControls
extends Control
## On-screen controls for phones: a steering wheel or stick under the left
## thumb, GAS / BRAKE / NITRO under the right, menu + mute top-left.
##
## Each control belongs to the finger (touch index) that pressed it until that
## finger lifts, so a thumb sliding off GAS keeps the throttle down. Read the
## state from `throttle`, `wheel_swept`, `stick` and `nitro`.

signal menu_pressed
signal mute_pressed
signal touch_mode_started
## The session's first touch, while its event is being handled (browsers only
## allow fullscreen from inside an input event).
signal first_touch

## True from the first touch of the session, or from load on phones.
static var touch_mode: bool = false
static var _touched: bool = false


static func reset_first_touch() -> void:
	_touched = false

## "wheel" or "stick".
var steer_mode: String = "wheel"
## +1 gas, -1 brake/reverse, 0 none or both.
var throttle: float = 0.0
## Wheel rotation from centre in radians (clockwise positive); 0 when released.
var wheel_swept: float = 0.0
## Stick deflection, -1..1 per axis in screen space; zero when released.
var stick: Vector2 = Vector2.ZERO
var nitro: bool = false
var steering_held: bool = false
## Drawn on the mute button; set by whoever owns the sound setting.
var muted: bool = false:
	set(value):
		muted = value
		queue_redraw()

## Narrowest column used for controls: below this they overlap the track edge.
const MIN_COLUMN := 170.0
const STRIP_COLOR := Color(0.07, 0.06, 0.05, 0.88)
const BUTTON_COLOR := Color(0.2, 0.13, 0.08, 0.85)
const BUTTON_LIT := Color("d9772f")
const RIM_COLOR := Color("f4e4c8")

var _owner: Dictionary = {}     # control name -> touch index
var _slide_anchor: float = 0.0  # x the wheel slide is measured from (where the thumb landed)


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	get_viewport().size_changed.connect(queue_redraw)


## Control rectangles for a visible area `view` (canvas coordinates).
func layout_rects(view: Rect2) -> Dictionary:
	var game_x := UIStyle.center_in(view, UIStyle.BASE_SIZE).x
	var col := maxf(game_x - view.position.x, MIN_COLUMN)
	var lx := view.position.x + col * 0.5
	var rx := view.end.x - col * 0.5
	var top := view.position.y
	var h := view.size.y
	var steer_r := minf(col * 0.46, 80.0)
	return {
		"steer": Rect2(Vector2(lx, top + h * 0.72) - Vector2.ONE * steer_r, Vector2.ONE * steer_r * 2.0),
		"gas": _box(Vector2(rx, top + h * 0.82), Vector2(130, 112)),
		"brake": _box(Vector2(rx, top + h * 0.6), Vector2(112, 64)),
		"fire": _box(Vector2(rx, top + h * 0.44), Vector2(100, 64)),   # reserved for weapons
		"nitro": _box(Vector2(rx, top + h * 0.27), Vector2(112, 72)),
		"menu": Rect2(view.position + Vector2(12, 12), Vector2(56, 48)),
		"mute": Rect2(view.position + Vector2(76, 12), Vector2(56, 48)),
	}


func _box(center: Vector2, size: Vector2) -> Rect2:
	return Rect2(center - size * 0.5, size)


func release_all() -> void:
	_owner.clear()
	_update_outputs()
	wheel_swept = 0.0
	stick = Vector2.ZERO
	steering_held = false
	queue_redraw()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED:
			release_all()
		NOTIFICATION_VISIBILITY_CHANGED:
			release_all()


func _input(event: InputEvent) -> void:
	if event is InputEventScreenTouch and event.pressed and not _touched:
		_touched = true
		first_touch.emit()
		if not touch_mode:
			touch_mode = true
			touch_mode_started.emit()
		queue_redraw()
	if not is_visible_in_tree():
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			_press(event.index, event.position)
		else:
			_release(event.index)
	elif event is InputEventScreenDrag:
		_drag_to(event.index, event.position)


func _press(index: int, pos: Vector2) -> void:
	var r := layout_rects(UIStyle.visible_rect(self))
	var steer: Rect2 = r["steer"]
	if not _owner.has("steer") and pos.distance_to(steer.get_center()) <= steer.size.x * 0.65:
		_owner["steer"] = index
		steering_held = true
		_slide_anchor = pos.x
		wheel_swept = 0.0
		_set_stick(pos, steer)
	elif r["menu"].grow(8.0).has_point(pos):
		menu_pressed.emit()
	elif r["mute"].grow(8.0).has_point(pos):
		mute_pressed.emit()
	else:
		for key in ["gas", "brake", "nitro"]:
			if not _owner.has(key) and (r[key] as Rect2).grow(10.0).has_point(pos):
				_owner[key] = index
				break
	_update_outputs()


func _release(index: int) -> void:
	for key in _owner.keys():
		if _owner[key] == index:
			_owner.erase(key)
			if key == "steer":
				steering_held = false
				wheel_swept = 0.0
				stick = Vector2.ZERO
	_update_outputs()


func _drag_to(index: int, pos: Vector2) -> void:
	if _owner.get("steer", -1) != index:
		return
	var steer: Rect2 = layout_rects(UIStyle.visible_rect(self))["steer"]
	# Wheel: sideways slide from the landing spot. Past full lock the anchor
	# follows the thumb, so sliding back steers less straight away.
	var dx := pos.x - _slide_anchor
	if dx > TouchSteer.SLIDE_RANGE:
		_slide_anchor = pos.x - TouchSteer.SLIDE_RANGE
	elif dx < -TouchSteer.SLIDE_RANGE:
		_slide_anchor = pos.x + TouchSteer.SLIDE_RANGE
	wheel_swept = TouchSteer.slide_steer(pos.x - _slide_anchor) * TouchSteer.WHEEL_MAX
	_set_stick(pos, steer)
	queue_redraw()


func _set_stick(pos: Vector2, steer: Rect2) -> void:
	stick = ((pos - steer.get_center()) / (steer.size.x * 0.5)).limit_length(1.0)


func _update_outputs() -> void:
	throttle = (1.0 if _owner.has("gas") else 0.0) - (1.0 if _owner.has("brake") else 0.0)
	nitro = _owner.has("nitro")
	queue_redraw()


# --------------------------------------------------------------------------
# Drawing
# --------------------------------------------------------------------------

func _draw() -> void:
	if not touch_mode:
		return
	var view := UIStyle.visible_rect(self)
	var game := Rect2(UIStyle.center_in(view, UIStyle.BASE_SIZE), UIStyle.BASE_SIZE)
	if game.position.x > view.position.x:
		draw_rect(Rect2(view.position, Vector2(game.position.x - view.position.x, view.size.y)), STRIP_COLOR)
		draw_rect(Rect2(Vector2(game.end.x, view.position.y), Vector2(view.end.x - game.end.x, view.size.y)), STRIP_COLOR)
	var r := layout_rects(view)
	if steer_mode == "wheel":
		_draw_wheel(r["steer"])
	else:
		_draw_stick(r["steer"])
	_draw_button(r["gas"], "GAS", _owner.has("gas"), Color("37b24d"))
	_draw_button(r["brake"], "BRAKE", _owner.has("brake"), Color("e23b3b"))
	_draw_button(r["nitro"], "NITRO", _owner.has("nitro"), Color("3a9fe2"))
	_draw_menu_icon(r["menu"])
	_draw_mute_icon(r["mute"])


func _draw_wheel(rect: Rect2) -> void:
	var c := rect.get_center()
	var rad := rect.size.x * 0.5
	var col := RIM_COLOR if steering_held else RIM_COLOR.darkened(0.25)
	draw_circle(c, rad, Color(0, 0, 0, 0.35))
	draw_arc(c, rad - 8.0, 0.0, TAU, 48, col, 12.0)
	for k in 3:
		var a := wheel_swept - PI / 2.0 + k * TAU / 3.0 + PI / 3.0
		draw_line(c, c + Vector2.from_angle(a) * (rad - 10.0), col, 8.0)
	draw_circle(c, rad * 0.22, col)
	# Top marker shows how far the wheel is turned.
	draw_circle(c + Vector2.from_angle(wheel_swept - PI / 2.0) * (rad - 8.0), 7.0, BUTTON_LIT)


func _draw_stick(rect: Rect2) -> void:
	var c := rect.get_center()
	var rad := rect.size.x * 0.5
	draw_circle(c, rad, Color(0, 0, 0, 0.35))
	draw_arc(c, rad - 3.0, 0.0, TAU, 48, RIM_COLOR.darkened(0.3), 4.0)
	draw_circle(c + stick * rad * 0.7, rad * 0.38, RIM_COLOR if steering_held else RIM_COLOR.darkened(0.25))


func _draw_button(rect: Rect2, text: String, lit: bool, accent: Color) -> void:
	draw_rect(rect, accent.darkened(0.1) if lit else BUTTON_COLOR)
	draw_rect(rect, accent, false, 3.0)
	var font := get_theme_default_font()
	var size := 22 if rect.size.y > 80.0 else 18
	var pos := Vector2(rect.position.x, rect.get_center().y + size * 0.35)
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, size, Color.WHITE if lit else RIM_COLOR)


func _draw_menu_icon(rect: Rect2) -> void:
	draw_rect(rect, BUTTON_COLOR)
	draw_rect(rect, BUTTON_LIT.darkened(0.3), false, 2.0)
	var c := rect.get_center()
	draw_colored_polygon(PackedVector2Array([c + Vector2(-12, 0), c + Vector2(8, -12), c + Vector2(8, 12)]), RIM_COLOR)


func _draw_mute_icon(rect: Rect2) -> void:
	draw_rect(rect, BUTTON_COLOR)
	draw_rect(rect, BUTTON_LIT.darkened(0.3), false, 2.0)
	var c := rect.get_center() + Vector2(-6, 0)
	draw_colored_polygon(PackedVector2Array([c + Vector2(-10, -5), c + Vector2(-4, -5), c + Vector2(4, -12),
			c + Vector2(4, 12), c + Vector2(-4, 5), c + Vector2(-10, 5)]), RIM_COLOR)
	if muted:
		draw_line(c + Vector2(9, -7), c + Vector2(21, 7), Color("e23b3b"), 3.0)
		draw_line(c + Vector2(21, -7), c + Vector2(9, 7), Color("e23b3b"), 3.0)
	else:
		draw_arc(c + Vector2(4, 0), 9.0, -0.8, 0.8, 8, RIM_COLOR, 2.5)
		draw_arc(c + Vector2(4, 0), 15.0, -0.8, 0.8, 10, RIM_COLOR, 2.5)
