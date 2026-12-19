class_name TrackRenderer
extends Node2D
## Draws a TrackData once (static canvas item).
##
## Two instances are used per race:
##  * Layer.GROUND  - background, verge, barriers, the driving surface with
##    procedural speckle, hill/slope shading, jump ramps, mud/sand/ice patches,
##    curbs, the start line, decor and the shadows cast by bridges.
##  * Layer.OVERLAY - things that sit *above* ground-level cars: bridge decks
##    (with railings and pillars) and tunnel roofs (a mountain with portals).

enum Layer { GROUND, OVERLAY }

const LIGHT_DIR := Vector2(-0.6, -0.8)   ## Light comes from the top-left.

const PALETTES := {
	"dirt": {
		"track": Color("b0623a"), "track_dark": Color("94502e"), "verge": Color("c7a06a"),
		"track_specks": [Color("94502e"), Color("a25a35"), Color("c27a52"), Color("cf8a62"), Color("8c7f72"), Color("d6a57b")],
		"verge_specks": [Color("b08a58"), Color("d4b07c"), Color("8f7a52")],
		"barrier_dark": Color("3b2615"), "barrier": Color("8a5a2e"), "barrier_top": Color("b07a44"),
		"curb_a": Color("e8e4d8"), "curb_b": Color("c8322a"),
		"roof": Color("7a5a3e"), "roof_top": Color("8f6c4a"), "roof_cap": Color("5d7a34"),
		"ramp_wood": Color("9b6a3c"), "ramp_edge": Color("4a2e16"), "plank": Color("8d6a44"),
		"grid_line": Color(1, 1, 1, 0.6), "bg_dark": 0.22, "tufts": true,
		"decor": "tyres_hay", "decor_count": 26, "deck_snow": false, "roof_pines": false,
	},
	"snow": {
		"track": Color("c3ceda"), "track_dark": Color("a3b1c1"), "verge": Color("eef3f8"),
		"track_specks": [Color("aab6c4"), Color("d6dee8"), Color("9aa8b8"), Color("e4eaf1"), Color("b6c2cf")],
		"verge_specks": [Color("ffffff"), Color("dbe4ec"), Color("c9d6e2")],
		"barrier_dark": Color("6e2a10"), "barrier": Color("e0662a"), "barrier_top": Color("ffa060"),
		"curb_a": Color("f4f6f8"), "curb_b": Color("2f6fd0"),
		"roof": Color("6b6a72"), "roof_top": Color("85848c"), "roof_cap": Color("f2f6fa"),
		"ramp_wood": Color("dfe8f0"), "ramp_edge": Color("7d93ab"), "plank": Color("7d6650"),
		"grid_line": Color(0.2, 0.3, 0.45, 0.6), "bg_dark": 0.08, "tufts": false,
		"decor": "snowy_pines", "decor_count": 34, "deck_snow": true, "roof_pines": true,
	},
	# Pale sand, cacti and bleached rocks.
	"desert": {
		"track": Color("d2a464"), "track_dark": Color("b98a4f"), "verge": Color("e8cf98"),
		"track_specks": [Color("b98a4f"), Color("c9995a"), Color("e0b878"), Color("a87c46"), Color("ecc98e")],
		"verge_specks": [Color("f2deae"), Color("d8b77c"), Color("c4a26c")],
		"barrier_dark": Color("4a2a12"), "barrier": Color("a5652e"), "barrier_top": Color("d08a48"),
		"curb_a": Color("f6efe0"), "curb_b": Color("2a8a8a"),
		"roof": Color("b0784a"), "roof_top": Color("c48a58"), "roof_cap": Color("e0bf86"),
		"ramp_wood": Color("8a5a30"), "ramp_edge": Color("3e2410"), "plank": Color("9a6a3c"),
		"grid_line": Color(0.35, 0.2, 0.08, 0.6), "bg_dark": 0.1, "tufts": false,
		"decor": "cacti", "decor_count": 30, "deck_snow": false, "roof_pines": false,
	},
	# Dark loam under a pine forest.
	"forest": {
		"track": Color("7a5236"), "track_dark": Color("62412a"), "verge": Color("8a7a4a"),
		"track_specks": [Color("62412a"), Color("6e4a30"), Color("8e6444"), Color("4f3624"), Color("9a7656")],
		"verge_specks": [Color("6e6a3a"), Color("a08c58"), Color("5a5a30")],
		"barrier_dark": Color("2a1a0c"), "barrier": Color("6e4a26"), "barrier_top": Color("94683a"),
		"curb_a": Color("eee8d8"), "curb_b": Color("2e7a3a"),
		"roof": Color("5e5244"), "roof_top": Color("706252"), "roof_cap": Color("3c6a30"),
		"ramp_wood": Color("a5743e"), "ramp_edge": Color("3a2410"), "plank": Color("8a6038"),
		"grid_line": Color(1, 1, 1, 0.55), "bg_dark": 0.18, "tufts": true,
		"decor": "forest", "decor_count": 48, "deck_snow": false, "roof_pines": true,
	},
	# Red rock canyon at sunset.
	"sunset": {
		"track": Color("c05a34"), "track_dark": Color("a24826"), "verge": Color("d88a5a"),
		"track_specks": [Color("a24826"), Color("b0502c"), Color("d47048"), Color("8e3e22"), Color("e08a5e")],
		"verge_specks": [Color("e8a070"), Color("c47448"), Color("b0603a")],
		"barrier_dark": Color("2e140a"), "barrier": Color("5a3a2a"), "barrier_top": Color("8a5e44"),
		"curb_a": Color("fff0dc"), "curb_b": Color("6a2a8a"),
		"roof": Color("8a3e26"), "roof_top": Color("a24e30"), "roof_cap": Color("c46a3e"),
		"ramp_wood": Color("7a4a2a"), "ramp_edge": Color("2e1608"), "plank": Color("7a5034"),
		"grid_line": Color(1, 0.95, 0.85, 0.6), "bg_dark": 0.14, "tufts": false,
		"decor": "boulders", "decor_count": 30, "deck_snow": false, "roof_pines": false,
	},
}

var track: TrackData
var layer: Layer = Layer.GROUND
var pal: Dictionary
var _rng := RandomNumberGenerator.new()


func setup(t: TrackData, which: Layer = Layer.GROUND) -> void:
	track = t
	layer = which
	pal = PALETTES.get(t.theme, PALETTES["dirt"])
	_rng.seed = t.decor_seed + (0 if which == Layer.GROUND else 991)
	queue_redraw()


func _draw() -> void:
	if track == null:
		return
	if layer == Layer.GROUND:
		_draw_ground()
	else:
		_draw_overlay()


# ==========================================================================
# Ground layer
# ==========================================================================

func _draw_ground() -> void:
	var view := Rect2(Vector2.ZERO, Vector2(1280, 720))
	# Plain margin for screens wider or taller than 16:9 (phones, odd windows).
	draw_rect(view.grow(1200.0), track.background)
	_draw_background(view)
	var hw := track.half_width
	var n := track.points.size()
	var verge: Color = pal["verge"]
	var dirt: Color = pal["track"]

	# Verge (run-off) with per-sample width so it funnels into bridges/tunnels.
	for i in n:
		if not _is_deck(i):
			draw_circle(track.points[i], track.walls[i] + 4.0, verge.darkened(0.25))
	for i in n:
		if not _is_deck(i):
			draw_circle(track.points[i], track.walls[i], verge)
	_scatter_band(hw, track.wall_distance(), 1400, pal["verge_specks"])
	# Driving surface
	for i in n:
		if not _is_deck(i):
			draw_circle(track.points[i], hw + 1.5, pal["track_dark"])
	for i in n:
		if not _is_deck(i):
			draw_circle(track.points[i], hw - 1.0, dirt)
	for i in n:
		if not _is_deck(i):
			draw_circle(track.points[i], hw * 0.45, dirt.darkened(0.05))
	_scatter_band(0.0, hw - 1.0, int(track.length * 2.2), pal["track_specks"])

	_draw_slope_shading()
	# Bridge shadows fall across the road below (soft: overlapping faint discs).
	for i in n:
		if _is_deck(i):
			var off := Vector2(0.45, 0.7) * track.heights[i]
			draw_circle(track.points[i] + off, hw + 6.0, Color(0, 0, 0, 0.045))
	_draw_patches()
	_draw_ramps()
	_draw_curbs()
	_draw_barriers()
	_draw_start_line()
	_draw_decor()


func _is_deck(i: int) -> bool:
	return track.sections[i] == TrackData.Section.DECK


func _draw_background(view: Rect2) -> void:
	var bg := track.background
	draw_rect(view, bg)
	for i in 140:
		var p := Vector2(_rng.randf_range(0, view.size.x), _rng.randf_range(0, view.size.y))
		var c := bg.darkened(_rng.randf_range(0.03, 0.12)) if _rng.randf() < 0.6 else bg.lightened(_rng.randf_range(0.03, 0.08))
		draw_circle(p, _rng.randf_range(10.0, 40.0), c)
	for i in 1800:
		var p := Vector2(_rng.randf_range(0, view.size.x), _rng.randf_range(0, view.size.y))
		var c := bg.lightened(0.18) if _rng.randf() < 0.5 else bg.darkened(pal["bg_dark"])
		draw_rect(Rect2(p, Vector2(2, 2)), c)
		if pal["tufts"] and _rng.randf() < 0.15:
			draw_line(p, p + Vector2(_rng.randf_range(-2, 2), -4), c.lightened(0.1), 1.0)


## Light/shade quads along the road wherever it climbs or falls.
func _draw_slope_shading() -> void:
	var n := track.points.size()
	var hw := track.half_width - 1.0
	for i in n:
		if _is_deck(i):
			continue
		var j := (i + 1) % n
		var slope := (track.heights[j] - track.heights[(i - 1 + n) % n]) / (2.0 * track.ds)
		if absf(slope) < 0.01:
			continue
		# A face rising along the tangent faces back towards -tangent.
		var shade := -slope * track.tangents[i].dot(LIGHT_DIR)
		var a := clampf(absf(shade) * 1.4, 0.0, 0.32)
		var col := Color(1, 1, 0.95, a) if shade > 0.0 else Color(0.1, 0.05, 0.0, a)
		var quad := PackedVector2Array([
			track.points[i] - track.normals[i] * hw, track.points[j] - track.normals[j] * hw,
			track.points[j] + track.normals[j] * hw, track.points[i] + track.normals[i] * hw])
		_fill_quad(quad, col)
	# Crest lines on hills: a faint light line where the slope flips sign.
	for i in n:
		var a2 := track.heights[(i - 1 + n) % n]
		var b2 := track.heights[i]
		var c2 := track.heights[(i + 1) % n]
		if b2 > 8.0 and b2 >= a2 and b2 > c2 and not _is_deck(i):
			draw_line(track.points[i] - track.normals[i] * hw, track.points[i] + track.normals[i] * hw, Color(1, 1, 1, 0.25), 2.0)


func _draw_ramps() -> void:
	var hw := track.half_width - 4.0
	for r in track.ramps:
		var lip: float = r["s_lip"]
		var rise: float = r["len"]
		var steps := int(rise / 6.0)
		var wood: Color = pal["ramp_wood"]
		var edge: Color = pal["ramp_edge"]
		for k in steps:
			var s0 := lip - rise + k * rise / steps
			var s1 := lip - rise + (k + 1) * rise / steps
			var lightness := float(k) / steps * 0.25
			var quad := PackedVector2Array([
				track.point_at(s0) - track.normal_at(s0) * hw, track.point_at(s1) - track.normal_at(s1) * hw,
				track.point_at(s1) + track.normal_at(s1) * hw, track.point_at(s0) + track.normal_at(s0) * hw])
			_fill_quad(quad, wood.lightened(lightness))
			draw_line(quad[0], quad[3], wood.darkened(0.25), 1.0)
		# Side rails and the lip.
		for side: float in [-1.0, 1.0]:
			draw_line(track.point_at(lip - rise) + track.normal_at(lip - rise) * hw * side,
				track.point_at(lip) + track.normal_at(lip) * hw * side, edge, 3.0)
		draw_line(track.point_at(lip) - track.normal_at(lip) * hw, track.point_at(lip) + track.normal_at(lip) * hw, edge, 4.0)
		# Chevrons pointing the way.
		var mid := lip - rise * 0.5
		var c := track.point_at(mid)
		var t := track.tangent_at(mid)
		var nn := track.normal_at(mid)
		for k in 2:
			var tip := c + t * (8.0 + k * 12.0)
			var col := Color("ffd84a")
			draw_line(tip - t * 8.0 - nn * 10.0, tip, col, 3.0)
			draw_line(tip - t * 8.0 + nn * 10.0, tip, col, 3.0)
		# Landing zone: scuffed, darker surface after the lip.
		for k in 6:
			var s := lip + 30.0 + k * 9.0
			draw_line(track.point_at(s) - track.normal_at(s) * hw * 0.8, track.point_at(s) + track.normal_at(s) * hw * 0.8,
				Color(0, 0, 0, 0.06), 6.0)


func _scatter_band(inner: float, outer: float, count: int, palette: Array) -> void:
	for i in count:
		var s := _rng.randf() * track.length
		var idx := int(s / track.ds) % track.points.size()
		if _is_deck(idx):
			continue
		var side := -1.0 if _rng.randf() < 0.5 else 1.0
		var lat := side * _rng.randf_range(inner, minf(outer, track.walls[idx]))
		var p := track.point_at(s) + track.normal_at(s) * lat
		var c: Color = palette[_rng.randi() % palette.size()]
		var sz := 1.0 if _rng.randf() < 0.7 else 2.0
		draw_rect(Rect2(p.floor(), Vector2(sz, sz)), c)


## Barrier line at a per-sample offset, split into runs that skip decks.
func _barrier_runs(side: float, extra: float) -> Array[PackedVector2Array]:
	var runs: Array[PackedVector2Array] = []
	var n := track.points.size()
	# Start at a deck sample if there is one, so runs never wrap mid-way.
	var start := 0
	for i in n:
		if _is_deck(i):
			start = i
			break
	var cur := PackedVector2Array()
	for k in n + 1:
		var i := (start + k) % n
		if _is_deck(i):
			if cur.size() > 1:
				runs.append(cur)
			cur = PackedVector2Array()
			continue
		cur.append(track.points[i] + track.normals[i] * (track.walls[i] + extra) * side)
	if cur.size() > 1:
		runs.append(cur)
	return runs


func _draw_barriers() -> void:
	for side: float in [-1.0, 1.0]:
		for line in _barrier_runs(side, 3.0):
			draw_polyline(line, pal["barrier_dark"], 7.0)
			for p in line:
				draw_circle(p, 3.5, pal["barrier_dark"])
			draw_polyline(line, pal["barrier"], 4.0)
		for line in _barrier_runs(side, 2.0):
			draw_polyline(line, pal["barrier_top"], 1.0)
		for line in _barrier_runs(side, 3.0):
			var step := int(40.0 / track.ds)
			for i in range(0, line.size() - 1, step):
				draw_rect(Rect2(line[i] - Vector2(2.5, 2.5), Vector2(5, 5)), pal["barrier_dark"])
				draw_rect(Rect2(line[i] - Vector2(1.5, 1.5), Vector2(3, 3)), pal["barrier_top"])


func _draw_curbs() -> void:
	var n := track.points.size()
	var seg := 3  # samples per curb block (~18px)
	for side: float in [-1.0, 1.0]:
		var i := 0
		while i < n:
			var j := (i + seg) % n
			if track.sections[i] != TrackData.Section.OPEN or track.sections[j] != TrackData.Section.OPEN:
				i += seg
				continue
			var bend := absf(track.turn_between(i * track.ds, 60.0))
			var a := track.points[i] + track.normals[i] * (track.half_width + 1.0) * side
			var b := track.points[j] + track.normals[j] * (track.half_width + 1.0) * side
			if bend > 0.3:
				var block := (i / seg) % 2 == 0
				draw_line(a, b, pal["curb_a"] if block else pal["curb_b"], 6.0)
			else:
				draw_line(a, b, Color(pal["curb_a"], 0.55), 2.0)
			i += seg


func _draw_patches() -> void:
	for patch in track.patches:
		var center: Vector2 = patch["pos"]
		var r: float = patch["r"]
		match int(patch["type"]):
			TrackData.Surface.MUD:
				_blob(center, r + 4.0, Color("6b4526"), 0.18)
				_blob(center, r, Color("4a2f1a"), 0.15)
				for k in 10:
					var p := center + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf() * r * 0.75
					draw_circle(p, _rng.randf_range(2.0, 6.0), Color("2f1d10"))
				for k in 8:
					var p := center + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf() * r * 0.7
					draw_arc(p, _rng.randf_range(3.0, 7.0), PI * 1.1, PI * 1.6, 6, Color(0.85, 0.75, 0.6, 0.35), 1.0)
			TrackData.Surface.SAND:
				_blob(center, r + 4.0, Color("c9a660"), 0.18)
				_blob(center, r, Color("e0c47e"), 0.15)
				for k in 6:
					var y := -r * 0.6 + k * r * 0.24
					var w := sqrt(maxf(0.0, r * r - y * y)) * 0.8
					draw_line(center + Vector2(-w, y), center + Vector2(w, y + 2.0), Color("c4a35c"), 1.0)
				for k in 60:
					var p := center + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf() * r
					draw_rect(Rect2(p, Vector2.ONE), Color("f3dea0"))
			TrackData.Surface.ICE:
				_blob(center, r + 3.0, Color("e8f6fd"), 0.12)
				_blob(center, r, Color("9fd3ec"), 0.12)
				_blob(center + Vector2(-r * 0.15, -r * 0.15), r * 0.7, Color("b9e2f4"), 0.1)
				# Cracks
				for k in 5:
					var p := center + Vector2.from_angle(_rng.randf() * TAU) * _rng.randf() * r * 0.4
					var dir := Vector2.from_angle(_rng.randf() * TAU)
					var pts := PackedVector2Array([p])
					for m in 4:
						p += dir.rotated(_rng.randf_range(-0.6, 0.6)) * _rng.randf_range(5.0, 10.0)
						if p.distance_to(center) > r * 0.9:
							break
						pts.append(p)
					if pts.size() > 1:
						draw_polyline(pts, Color(1, 1, 1, 0.7), 1.0)
				# Shine streaks
				for k in 3:
					var p := center + Vector2(-r * 0.35 + k * 8.0, -r * 0.35 + k * 5.0)
					draw_line(p, p + Vector2(10, -6), Color(1, 1, 1, 0.8), 2.0)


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
	for i in 4:
		var slot := track.grid_slot(i)
		var gp: Vector2 = slot["pos"]
		var fwd := Vector2.from_angle(slot["heading"])
		var side := Vector2(-fwd.y, fwd.x)
		var c1 := gp + fwd * 14.0 + side * 9.0
		var c2 := gp + fwd * 14.0 - side * 9.0
		var lc: Color = pal["grid_line"]
		draw_line(c1, c2, lc, 2.0)
		draw_line(c1, c1 - fwd * 8.0, lc, 2.0)
		draw_line(c2, c2 - fwd * 8.0, lc, 2.0)
	var wall := track.wall_distance_at(0.0) + 8.0
	for side2: float in [-1.0, 1.0]:
		draw_rect(Rect2(p + nrm * wall * side2 - Vector2(4, 4), Vector2(8, 8)), Color("2a2a2a"))
		draw_rect(Rect2(p + nrm * wall * side2 - Vector2(2, 2), Vector2(4, 4)), Color("e8e4d8"))


func _draw_decor() -> void:
	var placed := 0
	var tries := 0
	var clearance := track.wall_distance() + 16.0
	var target: int = pal["decor_count"]
	var kind: String = pal["decor"]
	while placed < target and tries < 1200:
		tries += 1
		var p := Vector2(_rng.randf_range(30, 1250), _rng.randf_range(50, 700))
		if _near_track(p, clearance):
			continue
		placed += 1
		if kind == "snowy_pines":
			_draw_pine(p, _rng.randf_range(0.8, 1.3))
		elif kind == "forest":
			if _rng.randf() < 0.8:
				_draw_pine(p, _rng.randf_range(0.9, 1.5))
			else:
				_draw_logs(p)
		elif kind == "cacti":
			if _rng.randf() < 0.55:
				_draw_cactus(p, _rng.randf_range(0.8, 1.3))
			else:
				_draw_rock(p, _rng.randf_range(5.0, 11.0), Color("d8cdb8"))
		elif kind == "boulders":
			if _rng.randf() < 0.7:
				_draw_rock(p, _rng.randf_range(7.0, 16.0), Color("9a4a2e"))
			else:
				_draw_shrub(p)
		elif _rng.randf() < 0.55:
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


func _near_track(p: Vector2, clearance: float) -> bool:
	var c2 := clearance * clearance
	for q in track.points:
		if p.distance_squared_to(q) < c2:
			return true
	return false


func _draw_pine(p: Vector2, sc: float) -> void:
	draw_circle(p + Vector2(4, 5) * sc, 9.0 * sc, Color(0.2, 0.3, 0.4, 0.18))
	for k in 3:
		var r := (10.0 - k * 3.0) * sc
		draw_circle(p - Vector2(0, k * 3.0) * sc, r, Color("2f5a3c").darkened(0.1 * (2 - k)))
	if pal["decor"] == "forest":
		draw_circle(p - Vector2(2, 8) * sc, 2.0 * sc, Color("5e8a4a"))   # sunlit tip
		return
	draw_circle(p - Vector2(2, 8) * sc, 2.5 * sc, Color("f4f8fb"))
	draw_circle(p + Vector2(3, -2) * sc, 2.0 * sc, Color("e6eef4"))


## Saguaro: a trunk with two arms, with a shadow and a light edge.
func _draw_cactus(p: Vector2, sc: float) -> void:
	var green := Color("4f8a46")
	var dark := Color("3a6a34")
	draw_circle(p + Vector2(6, 6) * sc, 7.0 * sc, Color(0, 0, 0, 0.18))
	draw_line(p + Vector2(0, 8) * sc, p + Vector2(0, -12) * sc, dark, 7.0 * sc)
	draw_line(p + Vector2(-1, 8) * sc, p + Vector2(-1, -12) * sc, green, 5.0 * sc)
	for side: float in [-1.0, 1.0]:
		var elbow := p + Vector2(7 * side, 0) * sc
		draw_line(p + Vector2(0, 2) * sc, elbow, dark, 5.0 * sc)
		draw_line(elbow, elbow + Vector2(0, -8 - 2 * side) * sc, dark, 5.0 * sc)
		draw_line(elbow + Vector2(-0.5, 0) * sc, elbow + Vector2(-0.5, -8 - 2 * side) * sc, green, 3.0 * sc)
	draw_circle(p + Vector2(-1, -12) * sc, 2.5 * sc, green)


func _draw_rock(p: Vector2, r: float, col: Color) -> void:
	draw_circle(p + Vector2(r * 0.35, r * 0.4), r, Color(0, 0, 0, 0.22))
	_blob(p, r, col.darkened(0.15), 0.25)
	draw_circle(p - Vector2(r * 0.3, r * 0.3), r * 0.45, col.lightened(0.15))


func _draw_shrub(p: Vector2) -> void:
	for k in 4:
		var o := Vector2(_rng.randf_range(-5, 5), _rng.randf_range(-4, 4))
		draw_circle(p + o, _rng.randf_range(3.0, 5.0), Color("6a7a3a").darkened(_rng.randf_range(0.0, 0.3)))


## A stack of cut logs, ends facing the camera.
func _draw_logs(p: Vector2) -> void:
	draw_rect(Rect2(p + Vector2(-11, -3), Vector2(26, 12)), Color(0, 0, 0, 0.2))
	for k in 3:
		var c := p + Vector2((k - 1) * 8.0, 0)
		draw_circle(c, 4.5, Color("6a4424"))
		draw_circle(c, 3.2, Color("d8b07a"))
		draw_circle(c, 1.0, Color("a07a4a"))
	for k in 2:
		var c := p + Vector2((k - 0.5) * 8.0, -6)
		draw_circle(c, 4.5, Color("6a4424"))
		draw_circle(c, 3.2, Color("d8b07a"))


# ==========================================================================
# Overlay layer: bridge decks and tunnel roofs
# ==========================================================================

func _draw_overlay() -> void:
	for t in track.tunnels:
		_draw_tunnel(t["s0"], t["s1"])
	_draw_decks()


func _deck_runs() -> Array[PackedInt32Array]:
	var runs: Array[PackedInt32Array] = []
	var n := track.points.size()
	var start := -1
	for i in n:
		if not _is_deck(i) and _is_deck((i + 1) % n):
			start = (i + 1) % n
			break
	if start < 0:
		return runs
	var cur := PackedInt32Array()
	for k in n:
		var i := (start + k) % n
		if _is_deck(i):
			cur.append(i)
		elif cur.size() > 0:
			runs.append(cur)
			cur = PackedInt32Array()
	if cur.size() > 0:
		runs.append(cur)
	return runs


func _draw_decks() -> void:
	var hw := track.half_width + 4.0
	var plank: Color = pal["plank"]
	for run in _deck_runs():
		# Pillars hanging below the deck edges (drawn first, deck covers their tops).
		for k in range(0, run.size(), 9):
			var i := run[k]
			var h := track.heights[i]
			for side: float in [-1.0, 1.0]:
				var e := track.points[i] + track.normals[i] * (hw - 3.0) * side
				draw_rect(Rect2(e - Vector2(3, 0), Vector2(6, h * 0.75)), Color("4d4a46"))
				draw_rect(Rect2(e - Vector2(3, 0), Vector2(2, h * 0.75)), Color("6f6b66"))
		# Deck thickness (side face), then the planks.
		for idx in run.size() - 1:
			var i := run[idx]
			var j := run[idx + 1]
			var quad := _quad(i, j, hw)
			var thick := PackedVector2Array()
			for v in quad:
				thick.append(v + Vector2(0, 6))
			_fill_quad(thick, Color("3a2716"))
		for idx in run.size() - 1:
			var i := run[idx]
			var j := run[idx + 1]
			var shade := 1.0 - float(idx % 2) * 0.06
			_fill_quad(_quad(i, j, hw), Color(plank.r * shade, plank.g * shade, plank.b * shade))
			draw_line(track.points[i] - track.normals[i] * hw, track.points[i] + track.normals[i] * hw, plank.darkened(0.3), 1.0)
		# Tyre wear down the middle of the deck.
		for side: float in [-1.0, 1.0]:
			var wear := PackedVector2Array()
			for i in run:
				wear.append(track.points[i] + track.normals[i] * track.half_width * 0.35 * side)
			draw_polyline(wear, Color(0, 0, 0, 0.12), 6.0)
		# Railings + posts
		for side: float in [-1.0, 1.0]:
			var rail := PackedVector2Array()
			for i in run:
				rail.append(track.points[i] + track.normals[i] * hw * side)
			draw_polyline(rail, Color("2e1d0f"), 5.0)
			draw_polyline(rail, Color("b8874f"), 2.0)
			for k in range(0, rail.size(), 4):
				draw_rect(Rect2(rail[k] - Vector2(2.5, 2.5), Vector2(5, 5)), Color("2e1d0f"))
		if pal["deck_snow"]:
			for side: float in [-1.0, 1.0]:
				var drift := PackedVector2Array()
				for i in run:
					drift.append(track.points[i] + track.normals[i] * (hw - 4.0) * side)
				draw_polyline(drift, Color(1, 1, 1, 0.8), 3.0)


## Quads become two triangles: on a tight bend the inner edge of a wide band
## can fold over, which a single polygon refuses to triangulate.
func _fill_quad(q: PackedVector2Array, col: Color) -> void:
	draw_colored_polygon(PackedVector2Array([q[0], q[1], q[2]]), col)
	draw_colored_polygon(PackedVector2Array([q[0], q[2], q[3]]), col)


func _quad(i: int, j: int, hw: float) -> PackedVector2Array:
	return PackedVector2Array([
		track.points[i] - track.normals[i] * hw, track.points[j] - track.normals[j] * hw,
		track.points[j] + track.normals[j] * hw, track.points[i] + track.normals[i] * hw])


func _draw_tunnel(s0: float, s1: float) -> void:
	var n := track.points.size()
	var i0 := int(s0 / track.ds)
	var span := int(fposmod(s1 - s0, track.length) / track.ds)
	var roof_hw := track.half_width + 26.0
	var roof: Color = pal["roof"]
	# Lumpy silhouette: boulders along both flanks (kept away from the portals).
	var lumps: Array = []
	for k in range(5, span - 5, 2):
		var i := (i0 + k) % n
		for side: float in [-1.0, 1.0]:
			var r := _rng.randf_range(10.0, 24.0)
			lumps.append([track.points[i] + track.normals[i] * (roof_hw - 2.0) * side, r])
	for l in lumps:
		draw_circle(l[0] + Vector2(3, 4), l[1] + 4.0, roof.darkened(0.45))
	for l in lumps:
		draw_circle(l[0], l[1], roof.darkened(0.12))
	# Mountain body: a slightly wider dark skirt, then the rock, then a cap.
	for k in span:
		var i := (i0 + k) % n
		var j := (i + 1) % n
		_fill_quad(_quad(i, j, roof_hw + 6.0), roof.darkened(0.35))
	for k in span:
		var i := (i0 + k) % n
		var j := (i + 1) % n
		_fill_quad(_quad(i, j, roof_hw), roof)
	for k in span:
		var i := (i0 + k) % n
		var j := (i + 1) % n
		var taper := minf(1.0, minf(k, span - k) / 6.0)
		_fill_quad(_quad(i, j, roof_hw * 0.55 * taper + 1.0), pal["roof_top"])
	# Patchy cap (snow, or grass on dirt tracks) instead of a flat stripe.
	for k in range(4, span - 4):
		var i := (i0 + k) % n
		if _rng.randf() < 0.55:
			var p := track.points[i] + track.normals[i] * _rng.randf_range(-roof_hw * 0.45, roof_hw * 0.45)
			draw_circle(p, _rng.randf_range(5.0, 13.0) * minf(1.0, minf(k, span - k) / 8.0), pal["roof_cap"])
	# Rocks / shrubs on top
	for k in 40:
		var s := s0 + _rng.randf() * span * track.ds
		var p := track.point_at(s) + track.normal_at(s) * _rng.randf_range(-roof_hw * 0.85, roof_hw * 0.85)
		var c := roof.darkened(0.25) if _rng.randf() < 0.6 else roof.lightened(0.2)
		draw_circle(p, _rng.randf_range(2.0, 5.0), c)
	if pal["roof_pines"]:
		for k in 6:
			var s := s0 + track.ds * span * (0.15 + 0.7 * _rng.randf())
			_draw_pine(track.point_at(s) + track.normal_at(s) * _rng.randf_range(-roof_hw * 0.6, roof_hw * 0.6), 0.8)
	# Portals at both ends: dark mouth framed by stone.
	for end in [[s0, 1.0], [s1, -1.0]]:
		var s: float = end[0]
		var inward: float = end[1]
		var c := track.point_at(s)
		var t := track.tangent_at(s) * inward
		var nn := track.normal_at(s)
		var w := track.half_width + 6.0
		var mouth := PackedVector2Array([c - nn * w, c + nn * w, c + nn * w + t * 10.0, c - nn * w + t * 10.0])
		draw_colored_polygon(mouth, Color("141210"))
		draw_line(c - nn * (w + 4.0), c + nn * (w + 4.0), Color("a49a8c"), 4.0)
		for k in 7:
			var q := c + nn * lerpf(-w - 2.0, w + 2.0, k / 6.0)
			draw_rect(Rect2(q - Vector2(3, 3), Vector2(6, 6)), Color("8a8174"))
