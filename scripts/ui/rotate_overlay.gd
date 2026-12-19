class_name RotateOverlay
extends Control
## Phones and tablets held upright: cover the game with a "turn it sideways"
## card. Tablets often have rotation locked, so the card says how to unlock it.

var _tablet := false


static func should_show(view: Rect2, touch: bool) -> bool:
	return touch and view.size.y > view.size.x


## Title and hint lines for the card.
static func message(tablet: bool) -> Array[String]:
	var device := "tablet" if tablet else "phone"
	return ["Turn your %s sideways" % device,
		"Dirt Dash plays in landscape.\nScreen not turning? Switch off rotation lock."]


func _ready() -> void:
	_tablet = WebShell.is_tablet()
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	get_viewport().size_changed.connect(refresh)
	refresh()


func refresh() -> void:
	set_shown(should_show(UIStyle.visible_rect(self), TouchControls.touch_mode))


## While shown, swallow taps so they can't press menu buttons hidden underneath.
func set_shown(on: bool) -> void:
	visible = on
	mouse_filter = Control.MOUSE_FILTER_STOP if on else Control.MOUSE_FILTER_IGNORE
	queue_redraw()


func _draw() -> void:
	var view := UIStyle.visible_rect(self)
	draw_rect(view, Color(0.07, 0.06, 0.05, 0.97))
	var c := view.get_center()
	# A phone outline turning sideways.
	var phone := Rect2(c + Vector2(-60, -170), Vector2(120, 200))
	draw_rect(phone, Color("f4e4c8"), false, 6.0)
	draw_circle(c + Vector2(0, 14), 6.0, Color("f4e4c8"))
	draw_arc(c + Vector2(0, -70), 140.0, -0.5, 0.5, 16, Color("ffb347"), 6.0)
	var tip := c + Vector2(0, -70) + Vector2.from_angle(0.5) * 140.0
	draw_colored_polygon(PackedVector2Array([tip + Vector2(-14, -4), tip + Vector2(10, -10), tip + Vector2(0, 14)]), Color("ffb347"))
	var font := get_theme_default_font()
	var text := message(_tablet)
	draw_string(font, Vector2(view.position.x, c.y + 110), text[0], HORIZONTAL_ALIGNMENT_CENTER, view.size.x, 40, Color("ffb347"))
	draw_multiline_string(font, Vector2(view.position.x, c.y + 160), text[1], HORIZONTAL_ALIGNMENT_CENTER, view.size.x, 22, -1, Color("d8c3a0"))
