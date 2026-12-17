class_name TrackRenderer
extends Node2D
## Draws a TrackData once (static canvas item): scrubland background, rough
## verge, wooden barriers, terracotta dirt with procedural gravel speckles,
## red/white curbs in corners, mud & sand patches and the start/finish line.

var track: TrackData
var _rng := RandomNumberGenerator.new()

const DIRT := Color("b0623a")
const DIRT_DARK := Color("94502e")
const VERGE := Color("c7a06a")
const BARRIER_DARK := Color("3b2615")
const BARRIER := Color("8a5a2e")
const BARRIER_TOP := Color("b07a44")


func setup(t: TrackData) -> void:
	track = t
	_rng.seed = t.decor_seed
	queue_redraw()


func _draw() -> void:
	if track == null:
		return
	var view := Rect2(Vector2.ZERO, Vector2(1280, 720))
	_draw_background(view)
	var hw := track.half_width
	var wall := track.wall_distance()

	# Verge (run-off) and the dirt ribbon: thick polylines + round joints.
	_ribbon(wall + 4.0, VERGE.darkened(0.25))
	_ribbon(wall, VERGE)
	_scatter_band(hw, wall, 1400, [VERGE.darkened(0.12), VERGE.lightened(0.1), Color("8f7a52")])
	_ribbon(hw + 1.5, DIRT_DARK)
	_ribbon(hw - 1.0, DIRT)
	# Subtle darker racing groove in the middle of the track.
	_ribbon(hw * 0.45, DIRT.darkened(0.06))
	_scatter_band(0.0, hw - 1.0, int(track.length * 2.2), [
		DIRT.darkened(0.16), DIRT.darkened(0.08), DIRT.lightened(0.1),
		DIRT.lightened(0.18), Color("8c7f72"), Color("d6a57b")])

	_draw_patches()
	_draw_curbs()
	_draw_barriers()
	_draw_start_line()
	_draw_decor()


func _draw_background(view: Rect2) -> void:
	draw_rect(view, track.background)
	# Low-frequency blotches + grass tufts.
	for i in 140:
		var p := Vector2(_rng.randf_range(0, view.size.x), _rng.randf_range(0, view.size.y))
		var c := track.background.darkened(_rng.randf_range(0.03, 0.12)) if _rng.randf() < 0.6 else track.background.lightened(_rng.randf_range(0.03, 0.08))
		draw_circle(p, _rng.randf_range(10.0, 40.0), c)
	for i in 1800:
		var p := Vector2(_rng.randf_range(0, view.size.x), _rng.randf_range(0, view.size.y))
		var c := track.background.lightened(0.18) if _rng.randf() < 0.5 else track.background.darkened(0.22)
		draw_rect(Rect2(p, Vector2(2, 2)), c)
		if _rng.randf() < 0.15:
			draw_line(p, p + Vector2(_rng.randf_range(-2, 2), -4), c.lightened(0.1), 1.0)


func _ribbon(half: float, col: Color) -> void:
	var pts := track.points.duplicate()
	pts.append(track.points[0])
	draw_polyline(pts, col, half * 2.0)
	for p in track.points:
		draw_circle(p, half, col)


func _scatter_band(inner: float, outer: float, count: int, palette: Array) -> void:
	for i in count:
		var s := _rng.randf() * track.length
		var side := -1.0 if _rng.randf() < 0.5 else 1.0
		var lat := side * _rng.randf_range(inner, outer)
		var p := track.point_at(s) + track.normal_at(s) * lat
		var c: Color = palette[_rng.randi() % palette.size()]
		var sz := 1.0 if _rng.randf() < 0.7 else 2.0
		draw_rect(Rect2(p.floor(), Vector2(sz, sz)), c)


func _offset_line(off: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in track.points.size():
		out.append(track.points[i] + track.normals[i] * off)
	out.append(out[0])
	return out


func _draw_barriers() -> void:
	var wall := track.wall_distance() + 3.0
	for side: float in [-1.0, 1.0]:
		var line := _offset_line(wall * side)
		draw_polyline(line, BARRIER_DARK, 7.0)
		for p in line:
			draw_circle(p, 3.5, BARRIER_DARK)
		draw_polyline(line, BARRIER, 4.0)
		draw_polyline(_offset_line((wall - 1.0) * side), BARRIER_TOP, 1.0)
		# Posts every ~40px
		var step := int(40.0 / track.ds)
		for i in range(0, line.size() - 1, step):
			draw_rect(Rect2(line[i] - Vector2(2.5, 2.5), Vector2(5, 5)), BARRIER_DARK)
			draw_rect(Rect2(line[i] - Vector2(1.5, 1.5), Vector2(3, 3)), BARRIER_TOP)


func _draw_curbs() -> void:
	var n := track.points.size()
	var seg := 3  # samples per curb block (~18px)
	for side: float in [-1.0, 1.0]:
		var i := 0
		while i < n:
			var bend := absf(track.turn_between(i * track.ds, 60.0))
			var a := track.points[i] + track.normals[i] * (track.half_width + 1.0) * side
			var j := (i + seg) % n
			var b := track.points[j] + track.normals[j] * (track.half_width + 1.0) * side
			if bend > 0.3:
				var block := (i / seg) % 2 == 0
				draw_line(a, b, Color("e8e4d8") if block else Color("c8322a"), 6.0)
			else:
				draw_line(a, b, Color(0.93, 0.88, 0.76, 0.55), 2.0)
			i += seg


func _draw_patches() -> void:
	for patch in track.patches:
		var center: Vector2 = patch["pos"]
		var r: float = patch["r"]
		var mud: bool = int(patch["type"]) == TrackData.Surface.MUD
		var base := Color("4a2f1a") if mud else Color("e0c47e")
		var rim := Color("6b4526") if mud else Color("c9a660")
		_blob(center, r + 4.0, rim, 0.18)
		_blob(center, r, base, 0.15)
		if mud:
			for k in 10:
				var p := center + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf() * r * 0.75
				draw_circle(p, _rng.randf_range(2.0, 6.0), Color("2f1d10"))
			for k in 8:
				var p := center + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf() * r * 0.7
				draw_arc(p, _rng.randf_range(3.0, 7.0), PI * 1.1, PI * 1.6, 6, Color(0.85, 0.75, 0.6, 0.35), 1.0)
		else:
			for k in 6:
				var y := -r * 0.6 + k * r * 0.24
				var w := sqrt(maxf(0.0, r * r - y * y)) * 0.8
				draw_line(center + Vector2(-w, y), center + Vector2(w, y + 2.0), Color("c4a35c"), 1.0)
			for k in 60:
				var p := center + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf() * r
				draw_rect(Rect2(p, Vector2.ONE), Color("f3dea0"))


func _blob(center: Vector2, r: float, col: Color, wobble: float) -> void:
	var pts := PackedVector2Array()
	var k := 22
	var phase := _rng.randf() * TAU
	for i in k:
		var a := TAU * i / k
		var rr := r * (1.0 + wobble * sin(a * 3.0 + phase) * 0.6 + _rng.randf_range(-wobble, wobble) * 0.5)
		pts.append(center + Vector2.from_angle(a) * rr)
	draw_colored_polygon(pts, col)


func _draw_start_line() -> void:
	var p := track.point_at(0.0)
	var t := track.tangent_at(0.0)
	var nrm := track.normal_at(0.0)
	var cells := 8
	var cell := track.half_width * 2.0 / cells
	for row in 2:
		for c in cells:
			var white := (c + row) % 2 == 0
			var base := p + nrm * (-track.half_width + c * cell) + t * (row * cell - cell)
			var quad := PackedVector2Array([base, base + nrm * cell, base + nrm * cell + t * cell, base + t * cell])
			draw_colored_polygon(quad, Color("f2efe6") if white else Color("1c1c1c"))
	# Grid boxes
	for i in 4:
		var slot := track.grid_slot(i)
		var gp: Vector2 = slot["pos"]
		var fwd := Vector2.from_angle(slot["heading"])
		var side := Vector2(-fwd.y, fwd.x)
		var c1 := gp + fwd * 14.0 + side * 9.0
		var c2 := gp + fwd * 14.0 - side * 9.0
		draw_line(c1, c2, Color(1, 1, 1, 0.6), 2.0)
		draw_line(c1, c1 - fwd * 8.0, Color(1, 1, 1, 0.6), 2.0)
		draw_line(c2, c2 - fwd * 8.0, Color(1, 1, 1, 0.6), 2.0)
	# Flag gantry posts
	var wall := track.wall_distance() + 8.0
	for side2: float in [-1.0, 1.0]:
		draw_rect(Rect2(p + nrm * wall * side2 - Vector2(4, 4), Vector2(8, 8)), Color("2a2a2a"))
		draw_rect(Rect2(p + nrm * wall * side2 - Vector2(2, 2), Vector2(4, 4)), Color("e8e4d8"))


func _draw_decor() -> void:
	# Tyre stacks and hay bales scattered outside the barriers.
	var placed := 0
	var tries := 0
	var clearance := track.wall_distance() + 16.0
	while placed < 26 and tries < 600:
		tries += 1
		var p := Vector2(_rng.randf_range(30, 1250), _rng.randf_range(50, 700))
		var proj := track.project(p)
		if absf(float(proj["lateral"])) < clearance:
			continue
		placed += 1
		if _rng.randf() < 0.55:
			for k in 3:
				var o := p + Vector2(k * 7.0 - 7.0, 0)
				draw_circle(o + Vector2(1, 2), 4.0, Color(0, 0, 0, 0.3))
				draw_circle(o, 4.0, Color("1d1d1d"))
				draw_circle(o, 1.6, Color("4a4a4a"))
		else:
			var rect := Rect2(p, Vector2(14, 8))
			draw_rect(Rect2(p + Vector2(2, 2), rect.size), Color(0, 0, 0, 0.3))
			draw_rect(rect, Color("d8b54a"))
			draw_line(p + Vector2(4, 0), p + Vector2(4, 8), Color("a88a2e"), 1.0)
			draw_line(p + Vector2(10, 0), p + Vector2(10, 8), Color("a88a2e"), 1.0)
