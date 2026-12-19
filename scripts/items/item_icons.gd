class_name ItemIcons
extends RefCounted
## Item and crate art, drawn in code (no image files) so it stays crisp at any
## size: each icon is a small illustration with an outline, two-tone shading
## and a highlight. draw(canvas, kind, centre, size) paints into any CanvasItem
## during its _draw().

enum Kind { NONE, OIL, ROCKET, SHIELD, NITRO }

const OUTLINE := Color(0.07, 0.06, 0.06)


static func draw(ci: CanvasItem, kind: int, c: Vector2, s: float) -> void:
	match kind:
		Kind.OIL:
			_oil(ci, c, s)
		Kind.ROCKET:
			_rocket(ci, c, s)
		Kind.SHIELD:
			_shield(ci, c, s)
		Kind.NITRO:
			_nitro(ci, c, s)


## Accent colour per item (button ring, banners).
static func accent(kind: int) -> Color:
	match kind:
		Kind.OIL:
			return Color("8d6cff")
		Kind.ROCKET:
			return Color("ff4b3e")
		Kind.SHIELD:
			return Color("3fb6ff")
		Kind.NITRO:
			return Color("ffb000")
	return Color("8f8270")


static func name_of(kind: int) -> String:
	match kind:
		Kind.OIL:
			return "OIL SLICK"
		Kind.ROCKET:
			return "ROCKET"
		Kind.SHIELD:
			return "SHIELD"
		Kind.NITRO:
			return "NITRO REFILL"
	return ""


# --------------------------------------------------------------------------
# Helpers
# --------------------------------------------------------------------------

static func _poly(ci: CanvasItem, pts: PackedVector2Array, fill: Color, line: float) -> void:
	ci.draw_colored_polygon(pts, fill)
	if line > 0.0:
		var closed := pts.duplicate()
		closed.append(pts[0])
		ci.draw_polyline(closed, OUTLINE, line, true)


static func _ellipse(c: Vector2, r: Vector2, n: int = 28, from: float = 0.0, to: float = TAU) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in n + 1:
		var a := lerpf(from, to, float(i) / n)
		pts.append(c + Vector2(cos(a) * r.x, sin(a) * r.y))
	return pts


static func _xf(pts: PackedVector2Array, c: Vector2, s: float, rot: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in pts:
		out.append(c + (p * s).rotated(rot))
	return out


# --------------------------------------------------------------------------
# Icons (s = overall size in px; artwork spans about s x s)
# --------------------------------------------------------------------------

## Glossy oil drop over a puddle with a rainbow sheen. Dark purple with a
## light rim so it still reads on a dark button.
static func _oil(ci: CanvasItem, c: Vector2, s: float) -> void:
	var lw := maxf(s * 0.045, 1.5)
	var rim := Color("b9a6ff")
	# Puddle: wobbly ellipse with a light edge.
	var puddle := PackedVector2Array()
	for i in 36:
		var a := TAU * i / 36.0
		var wob := 1.0 + 0.1 * sin(a * 3.0 + 0.6) + 0.05 * sin(a * 5.0)
		puddle.append(c + Vector2(0, s * 0.3) + Vector2(cos(a) * s * 0.46, sin(a) * s * 0.15) * wob)
	ci.draw_colored_polygon(puddle, Color("2a2140"))
	var closed := puddle.duplicate()
	closed.append(puddle[0])
	ci.draw_polyline(closed, rim, lw * 0.8, true)
	# Rainbow sheen.
	var sheen := [Color(1.0, 0.4, 0.8, 0.8), Color(0.3, 0.85, 1.0, 0.8), Color(0.5, 1.0, 0.5, 0.75)]
	for i in sheen.size():
		ci.draw_arc(c + Vector2(s * 0.02, s * 0.3), s * (0.17 + 0.055 * i), PI * 0.08, PI * 0.42, 12, sheen[i], maxf(s * 0.03, 1.3), true)
	# Drop: round bottom, pointed top, with a darker right side for roundness.
	var dc := c
	var r := s * 0.25
	var shapes := oil_drop_shapes(c, s)
	var drop: PackedVector2Array = shapes[0]
	ci.draw_colored_polygon(drop, Color("3b2d63"))
	ci.draw_colored_polygon(shapes[1], Color("24193f"))
	var dclosed := drop.duplicate()
	dclosed.append(drop[0])
	ci.draw_polyline(dclosed, rim, lw, true)
	# Gloss.
	ci.draw_colored_polygon(_ellipse(dc + Vector2(-r * 0.42, -r * 0.1), Vector2(r * 0.15, r * 0.36), 16), Color(1, 1, 1, 0.9))
	ci.draw_circle(dc + Vector2(-r * 0.4, r * 0.55), r * 0.09, Color(1, 1, 1, 0.6))


## The oil icon's drop outline and its shaded right half, centred on `c`.
static func oil_drop_shapes(c: Vector2, s: float) -> Array[PackedVector2Array]:
	var r := s * 0.25
	var tip := c + Vector2(0, -s * 0.47)
	var drop := PackedVector2Array()
	for i in 25:
		var a := lerpf(-0.2 * PI, 1.2 * PI, i / 24.0)
		drop.append(c + Vector2(cos(a), sin(a)) * r)
	drop.append(tip)
	var shade := PackedVector2Array([tip])
	# Down the right side to the very bottom, then straight back up to the tip.
	for i in 13:
		var a := lerpf(-0.2 * PI, 0.5 * PI, i / 12.0)
		shade.append(c + Vector2(cos(a), sin(a)) * r)
	return [drop, shade]


## Silver rocket with red nose and fins, a porthole and an exhaust flame,
## tilted up to the right.
static func _rocket(ci: CanvasItem, c: Vector2, s: float, rot: float = -PI / 4.0) -> void:
	var lw := maxf(s * 0.045, 1.5)
	var k := s / 100.0
	# Flame (behind).
	var flame := _xf(PackedVector2Array([Vector2(-30, -9), Vector2(-52, -4), Vector2(-44, 0), Vector2(-58, 5), Vector2(-30, 9)]), c, k, rot)
	ci.draw_colored_polygon(flame, Color("ff9a1f"))
	ci.draw_colored_polygon(_xf(PackedVector2Array([Vector2(-30, -5), Vector2(-44, 0), Vector2(-30, 5)]), c, k, rot), Color("fff1a8"))
	# Fins.
	for side in [-1.0, 1.0]:
		var fin := _xf(PackedVector2Array([Vector2(-14, 10 * side), Vector2(-34, 24 * side), Vector2(-36, 12 * side), Vector2(-30, 8 * side)]), c, k, rot)
		_poly(ci, fin, Color("d8322a"), lw)
	# Body.
	var body := PackedVector2Array()
	for p in [Vector2(-32, -11), Vector2(18, -11)]:
		body.append(p)
	for i in 9:   # rounded nose
		var a := lerpf(-PI / 2.0, PI / 2.0, i / 8.0)
		body.append(Vector2(18, 0) + Vector2(cos(a) * 24, sin(a) * 11))
	body.append(Vector2(-32, 11))
	_poly(ci, _xf(body, c, k, rot), Color("e9edf2"), lw)
	# Lower shading band.
	ci.draw_colored_polygon(_xf(PackedVector2Array([Vector2(-31, 4), Vector2(30, 4), Vector2(38, 7), Vector2(-31, 10)]), c, k, rot), Color("aeb7c2"))
	# Red nose cone.
	var nose := PackedVector2Array([Vector2(22, -10.5)])
	for i in 9:
		var a := lerpf(-PI / 2.0, PI / 2.0, i / 8.0)
		nose.append(Vector2(18, 0) + Vector2(cos(a) * 24, sin(a) * 11))
	nose.append(Vector2(22, 10.5))
	_poly(ci, _xf(nose, c, k, rot), Color("e23b3b"), lw)
	# Porthole.
	var ph := c + (Vector2(-2, 0) * k).rotated(rot)
	ci.draw_circle(ph, 8.5 * k, OUTLINE)
	ci.draw_circle(ph, 6.5 * k, Color("3fb6ff"))
	ci.draw_circle(ph + (Vector2(-2, -2) * k).rotated(rot), 2.2 * k, Color(1, 1, 1, 0.9))
	# Body highlight.
	ci.draw_line(c + (Vector2(-26, -6.5) * k).rotated(rot), c + (Vector2(12, -6.5) * k).rotated(rot), Color(1, 1, 1, 0.9), maxf(2.5 * k, 1.0), true)


## Blue badge shield with a gold rim, a star and a glossy shine.
static func _shield(ci: CanvasItem, c: Vector2, s: float) -> void:
	var lw := maxf(s * 0.045, 1.5)
	var k := s / 100.0
	var outer := PackedVector2Array()
	var top := -44.0
	outer.append(Vector2(0, top - 4))
	for i in 7:   # gently curved top edge, high in the middle
		var t := i / 6.0
		outer.append(Vector2(lerpf(4, 38, t), top + 2 + 6 * t * t))
	for i in 13:   # sides curve down to a point
		var t := i / 12.0
		outer.append(Vector2(38 * (1.0 - t * t) * cos(t * 0.5), lerpf(top + 8, 46, t)))
	var full := outer.duplicate()
	for i in range(outer.size() - 2, 0, -1):
		full.append(Vector2(-outer[i].x, outer[i].y))
	_poly(ci, _xf(full, c, k, 0.0), Color("f2c21b"), lw)   # gold rim
	var inner := PackedVector2Array()
	for p in full:
		inner.append(p * 0.8 + Vector2(0, 1.5))
	ci.draw_colored_polygon(_xf(inner, c, k, 0.0), Color("2f7fe0"))
	# Right half darker for depth.
	var half := PackedVector2Array([Vector2(0, -36)])
	for p in inner:
		if p.x > 0.5:
			half.append(p)
	half.append(Vector2(0, 38))
	ci.draw_colored_polygon(_xf(half, c, k, 0.0), Color("2463b8"))
	# Star.
	var star := PackedVector2Array()
	for i in 10:
		var a := -PI / 2.0 + TAU * i / 10.0
		var r := 18.0 if i % 2 == 0 else 7.5
		star.append(Vector2(cos(a), sin(a)) * r + Vector2(0, -1))
	_poly(ci, _xf(star, c, k, 0.0), Color("fff3c4"), maxf(lw * 0.7, 1.2))
	# Shine.
	ci.draw_colored_polygon(_xf(PackedVector2Array([Vector2(-26, -30), Vector2(-12, -32), Vector2(-24, 8), Vector2(-29, -8)]), c, k, 0.0), Color(1, 1, 1, 0.35))


## Blue nitro bottle with a valve and a yellow lightning bolt.
static func _nitro(ci: CanvasItem, c: Vector2, s: float) -> void:
	var lw := maxf(s * 0.045, 1.5)
	var k := s / 100.0
	# Neck and valve (drawn first: the bottle's shoulders overlap the neck).
	_poly(ci, _xf(PackedVector2Array([Vector2(-11, -44), Vector2(11, -44), Vector2(11, -28), Vector2(-11, -28)]), c, k, 0.0), Color("c9d0d8"), lw)
	_poly(ci, _xf(PackedVector2Array([Vector2(-18, -56), Vector2(18, -56), Vector2(18, -43), Vector2(-18, -43)]), c, k, 0.0), Color("eef2f6"), lw)
	_poly(ci, _xf(PackedVector2Array([Vector2(18, -53), Vector2(30, -53), Vector2(30, -46), Vector2(18, -46)]), c, k, 0.0), Color("e23b3b"), lw * 0.8)
	# Bottle: shoulders and body.
	var bottle := PackedVector2Array()
	for i in 9:   # domed shoulders up to the neck
		var a := lerpf(PI, PI * 1.5, i / 8.0)
		bottle.append(Vector2(-8, -22) + Vector2(cos(a) * 18, sin(a) * 12))
	for i in 9:
		var a := lerpf(PI * 1.5, TAU, i / 8.0)
		bottle.append(Vector2(8, -22) + Vector2(cos(a) * 18, sin(a) * 12))
	bottle.append(Vector2(26, 40))
	for i in 7:
		var a := lerpf(0.0, PI, i / 6.0)
		bottle.append(Vector2(0, 40) + Vector2(cos(a) * 26, sin(a) * 8))
	bottle.append(Vector2(-26, -22))
	_poly(ci, _xf(bottle, c, k, 0.0), Color("2f7fe0"), lw)
	# Shading on the right, label band.
	ci.draw_colored_polygon(_xf(PackedVector2Array([Vector2(13, -31), Vector2(22, -28), Vector2(26, -22), Vector2(26, 40), Vector2(13, 47)]), c, k, 0.0), Color("2463b8"))
	ci.draw_colored_polygon(_xf(PackedVector2Array([Vector2(-26, -8), Vector2(26, -8), Vector2(26, 28), Vector2(-26, 28)]), c, k, 0.0), Color("1b2d4a"))
	# Lightning bolt.
	var bolt := PackedVector2Array([Vector2(4, -14), Vector2(-12, 12), Vector2(-1, 12), Vector2(-6, 34), Vector2(12, 4), Vector2(1, 4), Vector2(8, -14)])
	_poly(ci, _xf(bolt, c + Vector2(0, -2 * k), k, 0.0), Color("ffd84a"), maxf(lw * 0.7, 1.2))
	# Shine.
	ci.draw_line(c + Vector2(-18, -18) * k, c + Vector2(-18, 36) * k, Color(1, 1, 1, 0.45), maxf(5.0 * k, 1.5), true)


## A rocket in flight, pointing along `angle`.
static func draw_rocket(ci: CanvasItem, c: Vector2, s: float, angle: float) -> void:
	_rocket(ci, c, s, angle)


## An oil slick on the track: a dark, wobbly puddle with a rainbow sheen.
## `alpha` fades it out as it dries.
static func draw_slick(ci: CanvasItem, c: Vector2, r: float, seed_value: int, alpha: float = 1.0) -> void:
	var ph := float(seed_value % 97) * 0.37
	var pts := PackedVector2Array()
	for i in 28:
		var a := TAU * i / 28.0
		var wob := 1.0 + 0.16 * sin(a * 3.0 + ph) + 0.09 * sin(a * 5.0 + ph * 2.0)
		pts.append(c + Vector2(cos(a), sin(a) * 0.8) * r * wob)
	ci.draw_colored_polygon(pts, Color(0.09, 0.07, 0.12, 0.9 * alpha))
	ci.draw_colored_polygon(_ellipse(c + Vector2(r * 0.15, r * 0.1), Vector2(r * 0.55, r * 0.4), 16), Color(0.05, 0.04, 0.07, 0.9 * alpha))
	var sheen := [Color(1.0, 0.4, 0.8, 0.55 * alpha), Color(0.3, 0.85, 1.0, 0.55 * alpha), Color(0.5, 1.0, 0.5, 0.5 * alpha)]
	for i in sheen.size():
		ci.draw_arc(c + Vector2(-r * 0.1, -r * 0.05), r * (0.35 + 0.15 * i), PI * 1.1 + ph * 0.1, PI * 1.6 + ph * 0.1, 10, sheen[i], 1.6, true)
	ci.draw_circle(c + Vector2(-r * 0.35, -r * 0.3), r * 0.12, Color(1, 1, 1, 0.5 * alpha))


## A mystery crate: a bevelled wooden box with a glowing "?" (spins on the
## track; `spin` 0..1 squashes it sideways like a turning box).
static func draw_crate(ci: CanvasItem, c: Vector2, s: float, spin: float = 0.0, glow: float = 1.0) -> void:
	var sq := 0.55 + 0.45 * absf(cos(spin * PI))
	ci.draw_circle(c, s * 0.78, Color(1.0, 0.85, 0.3, 0.14 * glow))
	ci.draw_circle(c, s * 0.64, Color(1.0, 0.85, 0.3, 0.2 * glow))
	ci.draw_set_transform(c, 0.0, Vector2(sq, 1.0))
	var h := s * 0.5
	var lw := maxf(s * 0.07, 1.2)
	var box := StyleBoxFlat.new()
	box.bg_color = Color("c98a44")
	box.set_corner_radius_all(int(maxf(s * 0.14, 2.0)))
	box.border_color = OUTLINE
	box.set_border_width_all(int(maxf(lw, 1.0)))
	box.anti_aliasing = true
	ci.draw_style_box(box, Rect2(-h, -h, h * 2.0, h * 2.0))
	# Bevel: light top-left, dark bottom-right inner frame.
	var inset := h * 0.22
	ci.draw_rect(Rect2(-h + lw, -h + lw, h * 2.0 - lw * 2.0, inset - lw * 0.5), Color("e7b46a"))
	ci.draw_rect(Rect2(-h + lw, h - inset, h * 2.0 - lw * 2.0, inset - lw), Color("9b622c"))
	ci.draw_rect(Rect2(-h + inset, -h + inset, h * 2.0 - inset * 2.0, h * 2.0 - inset * 2.0), Color("b87a3a"))
	# Glowing question mark, centred.
	var font := ThemeDB.fallback_font
	var fs := int(s * 0.82)
	var asc := font.get_ascent(fs)
	var w := font.get_string_size("?", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var at := Vector2(-w * 0.5, asc * 0.36)
	ci.draw_string_outline(font, at, "?", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, int(maxf(s * 0.14, 2.0)), OUTLINE)
	ci.draw_string(font, at, "?", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color("fff1a8"))
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
