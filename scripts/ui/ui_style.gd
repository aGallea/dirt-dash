class_name UIStyle
extends RefCounted
## Tiny helper for the chunky retro look shared by menus.

## The game world is 1280x720; wider or taller screens see extra margin around it.
const BASE_SIZE := Vector2(1280, 720)


## The part of the screen currently visible, in canvas coordinates.
static func visible_rect(node: CanvasItem) -> Rect2:
	return node.get_viewport_rect()


## Top-left position that centres a box of `size` inside `rect`.
static func center_in(rect: Rect2, size: Vector2) -> Vector2:
	return rect.position + (rect.size - size) * 0.5


static func panel_box(bg: Color = Color(0.09, 0.07, 0.05, 0.92), border: Color = Color("d9772f")) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(3)
	sb.set_corner_radius_all(2)
	sb.set_content_margin_all(18)
	sb.shadow_color = Color(0, 0, 0, 0.5)
	sb.shadow_size = 6
	sb.shadow_offset = Vector2(4, 4)
	return sb


static func style_button(b: Button, accent: Color = Color("d9772f")) -> void:
	b.custom_minimum_size = Vector2(0, 40)
	b.add_theme_font_size_override("font_size", 18)
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.2, 0.13, 0.08)
	normal.border_color = accent.darkened(0.3)
	normal.set_border_width_all(2)
	normal.set_content_margin_all(6)
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.35, 0.2, 0.1)
	hover.border_color = accent
	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = accent.darkened(0.2)
	var focus := hover.duplicate() as StyleBoxFlat
	focus.border_color = Color("ffd84a")
	focus.set_border_width_all(3)
	b.add_theme_stylebox_override("normal", normal)
	b.add_theme_stylebox_override("hover", hover)
	b.add_theme_stylebox_override("pressed", pressed)
	b.add_theme_stylebox_override("focus", focus)
	b.add_theme_color_override("font_color", Color("f4e4c8"))
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	b.add_theme_color_override("font_focus_color", Color("ffd84a"))


static func label(text: String, size: int, col: Color = Color("f4e4c8"), align: HorizontalAlignment = HORIZONTAL_ALIGNMENT_CENTER) -> Label:
	var l := Label.new()
	l.text = text
	l.horizontal_alignment = align
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", col)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	l.add_theme_constant_override("outline_size", 4)
	return l
