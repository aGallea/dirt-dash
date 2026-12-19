class_name TouchControls
extends Control
## On-screen controls for phones: a floating stick (point where to go) or a
## slide wheel under the left thumb, GAS / BRAKE / NITRO under the right, menu + mute top-left.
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
## Every finger down anywhere (menus included): a moment browsers allow fullscreen.
signal touched

## True from the first touch of the session, or from load on phones.
static var touch_mode: bool = false
static var _touched: bool = false


static func reset_first_touch() -> void:
	_touched = false

## "stick" or "wheel".
var steer_mode: String = "stick"
## +1 gas, -1 brake/reverse, 0 none or both.
var throttle: float = 0.0
## Wheel rotation from centre in radians (clockwise positive); 0 when released.
var wheel_swept: float = 0.0
## Stick deflection, -1..1 per axis in screen space; zero when released.
var stick: Vector2 = Vector2.ZERO
## Where the stick is centred: where the thumb landed (it follows a thumb
## pushed past its edge). Only meaningful while `steering_held`.
var stick_origin: Vector2 = Vector2.ZERO
var nitro: bool = false
var fire: bool = false
## The held item, shown on the FIRE button (ItemIcons.Kind); set by PlayerInput.
var item_kind: int = 0:
	set(value):
		if value != item_kind:
			item_kind = value
			queue_redraw()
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
		# Square buttons; the rects are what's drawn and also the hit areas.
		"gas": _box(Vector2(rx, top + h * 0.80), Vector2.ONE * 124.0),
		"brake": _box(Vector2(rx, top + h * 0.585), Vector2.ONE * 92.0),
		"fire": _box(Vector2(rx, top + h * 0.44), Vector2.ONE * 84.0),   # uses the held item
		"nitro": _box(Vector2(rx, top + h * 0.30), Vector2.ONE * 92.0),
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
	if event is InputEventScreenTouch and event.pressed:
		touched.emit()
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
	if r["menu"].grow(8.0).has_point(pos):
		menu_pressed.emit()
	elif r["mute"].grow(8.0).has_point(pos):
		mute_pressed.emit()
	elif not _owner.has("steer") and _in_steer_zone(pos):
		_owner["steer"] = index
		steering_held = true
		_slide_anchor = pos.x
		wheel_swept = 0.0
		stick_origin = pos
		stick = Vector2.ZERO
	else:
		for key in ["gas", "brake", "nitro", "fire"]:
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


## The left side of the screen steers: the thumb can land anywhere there.
func _in_steer_zone(pos: Vector2) -> bool:
	var view := UIStyle.visible_rect(self)
	return pos.x < view.position.x + view.size.x * 0.4


## Stick deflection from where the thumb landed; pushed past the edge, the
## stick is dragged along so it never runs out.
func _set_stick(pos: Vector2, steer: Rect2) -> void:
	var rad := steer.size.x * 0.5
	var v := pos - stick_origin
	if v.length() > rad:
		stick_origin = pos - v.normalized() * rad
		v = pos - stick_origin
	stick = v / rad


func _update_outputs() -> void:
	throttle = (1.0 if _owner.has("gas") else 0.0) - (1.0 if _owner.has("brake") else 0.0)
	nitro = _owner.has("nitro")
	fire = _owner.has("fire")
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
	_draw_button(r["nitro"], "NITRO", _owner.has("nitro"), Color("ff8a1f"))
	_draw_fire(r["fire"])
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
	var c := stick_origin if steering_held else rect.get_center()
	var rad := rect.size.x * 0.5
	draw_circle(c, rad, Color(0, 0, 0, 0.35))
	draw_arc(c, rad - 3.0, 0.0, TAU, 48, RIM_COLOR.darkened(0.3), 4.0)
	draw_circle(c + stick * rad * 0.7, rad * 0.38, RIM_COLOR if steering_held else RIM_COLOR.darkened(0.25))


## A round pedal-style button: dark glass disc, coloured ring, icon and a
## small caption. Pressed, it fills with its colour and sinks a little.
func _draw_button(rect: Rect2, text: String, lit: bool, accent: Color) -> void:
	var c := rect.get_center()
	var rad := rect.size.x * 0.5 * (0.94 if lit else 1.0)
	_draw_pad(c, rad, Color(0.05, 0.05, 0.06, 0.72), accent.lightened(0.25) if lit else accent,
			Color(accent, 0.78) if lit else Color(0, 0, 0, 0), Color(accent, 0.45) if lit else Color(0, 0, 0, 0))
	var ink := Color.WHITE if lit else Color(0.96, 0.92, 0.85)
	var icon_c := c - Vector2(0, rad * 0.14)
	var s := rad * 0.56
	match text:
		"GAS":
			_icon_pedal(icon_c, Vector2(s * 0.95, s * 1.45), 4, ink)
		"BRAKE":
			_icon_pedal(icon_c, Vector2(s * 1.5, s * 1.05), 3, ink)
		"NITRO":
			_icon_flame(icon_c, s * 1.15, ink, accent.lightened(0.5) if not lit else Color("fff1a0"))
	var font := get_theme_default_font()
	var fs := 17 if rad > 50.0 else 15
	var at := Vector2(c.x - rad, c.y + rad * 0.74)
	draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_CENTER, rad * 2.0, fs, 3, Color(0, 0, 0, 0.6))
	draw_string(font, at, text, HORIZONTAL_ALIGNMENT_CENTER, rad * 2.0, fs, ink)


## Pedal: a plate that narrows towards the top (seen in perspective) with
## thick rubber ribs, on a short arm. size = width x height of the plate.
func _icon_pedal(c: Vector2, size: Vector2, ridges: int, ink: Color) -> void:
	var w := size.x * 0.5
	var h := size.y * 0.5
	var top := w * 0.72
	var plate := PackedVector2Array([
		c + Vector2(-top, -h), c + Vector2(top, -h), c + Vector2(w, h), c + Vector2(-w, h)])
	draw_colored_polygon(plate, ink)
	var outline := plate.duplicate()
	outline.append(plate[0])
	draw_polyline(outline, ink, maxf(size.x * 0.1, 3.0), true)   # rounds the corners
	var rib := Color(0.08, 0.08, 0.09, 0.9)
	for i in ridges:
		var t := (i + 0.75) / (ridges + 0.5)
		var y := lerpf(-h, h, t) + h * 0.1
		var half := lerpf(top, w, t) * 0.62
		draw_line(c + Vector2(-half, y), c + Vector2(half, y), rib, maxf(size.y / (ridges * 2.6), 2.5), true)
	draw_line(c + Vector2(0, h), c + Vector2(0, h + size.y * 0.22), ink, maxf(size.x * 0.16, 3.0), true)


## Flame: outer teardrop with a hotter inner core.
func _icon_flame(c: Vector2, s: float, ink: Color, core: Color) -> void:
	draw_colored_polygon(_flame_points(c + Vector2(0, s * 0.1), s), ink)
	draw_polyline(_flame_points(c + Vector2(0, s * 0.1), s), ink, 1.5, true)
	draw_colored_polygon(_flame_points(c + Vector2(0, s * 0.42), s * 0.5), core)


func _flame_points(base: Vector2, s: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	# Round bottom half...
	for i in 13:
		var a := PI * i / 12.0
		pts.append(base + Vector2(cos(a), sin(a) * 0.9) * s * 0.55)
	# ...curling up to a tip that leans a little to the right.
	for i in 9:
		var t := i / 8.0
		var x := lerpf(-s * 0.55, s * 0.12, t) - sin(t * PI) * s * 0.18
		pts.append(base + Vector2(x, -t * s * 1.25))
	for i in 9:
		var t := 1.0 - i / 8.0
		var x := lerpf(s * 0.55, s * 0.12, t) + sin(t * PI) * s * 0.05
		pts.append(base + Vector2(x, -t * s * 1.25 * (0.86 if t > 0.0 else 1.0)))
	pts.append(pts[0])
	return pts


## FIRE: shows the held item in its colour; dim and empty with nothing held.
func _draw_fire(rect: Rect2) -> void:
	var c := rect.get_center()
	var lit := _owner.has("fire")
	var has := item_kind != ItemIcons.Kind.NONE
	var accent := ItemIcons.accent(item_kind)
	var rad := rect.size.x * 0.5 * (0.94 if lit else 1.0)
	var glow := Color(accent, 0.3 + 0.15 * sin(Time.get_ticks_msec() / 160.0)) if has else Color(0, 0, 0, 0)
	_draw_pad(c, rad, Color(0.05, 0.05, 0.06, 0.72 if has else 0.45), accent if has else Color(accent, 0.5),
			Color(accent, 0.45) if lit and has else Color(0, 0, 0, 0), glow)
	if has:
		ItemIcons.draw(self, item_kind, c - Vector2(0, rad * 0.08), rad * 1.25)
		queue_redraw()   # keep the glow pulsing
	else:
		var font := ThemeDB.fallback_font
		var w := font.get_string_size("FIRE", HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		draw_string(font, c + Vector2(-w * 0.5, 5), "FIRE", HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color(1, 1, 1, 0.4))


## A right-thumb button: a rounded square with a drop shadow, a coloured rim,
## an optional fill (pressed) and an optional outer glow. Transparent = none.
func _draw_pad(c: Vector2, half: float, base: Color, rim: Color, fill: Color, glow: Color) -> void:
	var r := Rect2(c - Vector2.ONE * half, Vector2.ONE * half * 2.0)
	var corner := int(half * 0.28)
	var box := StyleBoxFlat.new()
	box.anti_aliasing = true
	box.set_corner_radius_all(corner)
	if glow.a > 0.0:
		box.bg_color = Color(0, 0, 0, 0)
		box.border_color = glow
		box.set_border_width_all(4)
		box.set_corner_radius_all(corner + 6)
		draw_style_box(box, r.grow(6.0))
		box.set_corner_radius_all(corner)
	box.border_color = Color(0, 0, 0, 0)
	box.set_border_width_all(0)
	box.bg_color = Color(0, 0, 0, 0.35)   # drop shadow
	draw_style_box(box, Rect2(r.position + Vector2(0, 3), r.size))
	box.bg_color = base
	draw_style_box(box, r)
	if fill.a > 0.0:
		box.bg_color = fill
		draw_style_box(box, r)
	box.bg_color = Color(0, 0, 0, 0)
	box.border_color = rim
	box.set_border_width_all(4)
	draw_style_box(box, r.grow(-1.0))


func _draw_small_button(rect: Rect2) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.05, 0.05, 0.06, 0.72)
	box.set_corner_radius_all(14)
	box.border_color = Color(1, 1, 1, 0.25)
	box.set_border_width_all(2)
	box.anti_aliasing = true
	draw_style_box(box, rect)


## Back to the menu: a "home" glyph (pause-menu style).
func _draw_menu_icon(rect: Rect2) -> void:
	_draw_small_button(rect)
	var c := rect.get_center()
	var ink := Color(0.96, 0.92, 0.85)
	for dy in [-9.0, 0.0, 9.0]:
		draw_line(c + Vector2(-12, dy), c + Vector2(12, dy), ink, 3.5, true)


func _draw_mute_icon(rect: Rect2) -> void:
	_draw_small_button(rect)
	var ink := Color(0.96, 0.92, 0.85)
	var c := rect.get_center() + Vector2(-6, 0)
	draw_colored_polygon(PackedVector2Array([c + Vector2(-10, -5), c + Vector2(-4, -5), c + Vector2(4, -12),
			c + Vector2(4, 12), c + Vector2(-4, 5), c + Vector2(-10, 5)]), ink)
	if muted:
		draw_line(c + Vector2(9, -7), c + Vector2(21, 7), Color("ff5a4a"), 3.0, true)
		draw_line(c + Vector2(21, -7), c + Vector2(9, 7), Color("ff5a4a"), 3.0, true)
	else:
		draw_arc(c + Vector2(4, 0), 9.0, -0.8, 0.8, 12, ink, 2.5, true)
		draw_arc(c + Vector2(4, 0), 15.0, -0.8, 0.8, 14, ink, 2.5, true)
