class_name TrackData
extends RefCounted
## Pure track geometry + queries. Built from a JSON file in res://tracks/.
##
## The JSON holds a closed loop of control points; they are smoothed with a
## Catmull-Rom spline and resampled at even arc-length spacing. Everything the
## game needs (surface lookup, wall distance, lap progress, AI targets) is
## answered from that centerline.

enum Surface { DIRT, MUD, SAND, OFFTRACK }

const SAMPLE_SPACING := 6.0
const CHECKPOINT_COUNT := 8

var name: String = "Track"
var description: String = ""
var half_width: float = 40.0      ## Half width of the driveable dirt.
var verge_width: float = 22.0     ## Rough run-off between dirt edge and the barrier.
var background: Color = Color("5a6630")
var decor_seed: int = 1
var control_points: PackedVector2Array = PackedVector2Array()

var points: PackedVector2Array = PackedVector2Array()   ## Even-spaced centerline (closed, no repeat).
var tangents: PackedVector2Array = PackedVector2Array()
var normals: PackedVector2Array = PackedVector2Array()  ## Points to the right of travel direction.
var length: float = 0.0
var ds: float = SAMPLE_SPACING
var patches: Array[Dictionary] = []  ## {type:int, pos:Vector2, r:float}


static func load_from_file(path: String) -> TrackData:
	var text := FileAccess.get_file_as_string(path)
	if text.is_empty():
		push_error("TrackData: cannot read %s" % path)
		return null
	var data: Variant = JSON.parse_string(text)
	if typeof(data) != TYPE_DICTIONARY:
		push_error("TrackData: invalid JSON in %s" % path)
		return null
	var t := TrackData.new()
	t._init_from_dict(data)
	return t


func _init_from_dict(d: Dictionary) -> void:
	name = str(d.get("name", "Track"))
	description = str(d.get("description", ""))
	half_width = float(d.get("half_width", 40.0))
	verge_width = float(d.get("verge_width", 22.0))
	background = Color(str(d.get("background", "#5a6630")))
	decor_seed = int(d.get("decor_seed", 1))
	control_points = PackedVector2Array()
	for p in d.get("points", []):
		control_points.append(Vector2(float(p[0]), float(p[1])))
	patches.clear()
	for p in d.get("patches", []):
		var ty := Surface.MUD
		if str(p.get("type", "mud")) == "sand":
			ty = Surface.SAND
		patches.append({"type": ty, "pos": Vector2(float(p["x"]), float(p["y"])), "r": float(p["r"])})
	_build()


func _build() -> void:
	# 1) Dense Catmull-Rom polyline through the control points.
	var dense := PackedVector2Array()
	var n := control_points.size()
	var steps := 24
	for i in n:
		var p0 := control_points[(i - 1 + n) % n]
		var p1 := control_points[i]
		var p2 := control_points[(i + 1) % n]
		var p3 := control_points[(i + 2) % n]
		for k in steps:
			var t := float(k) / steps
			dense.append(_catmull(p0, p1, p2, p3, t))
	# 2) Resample at even arc length.
	var cum := PackedFloat32Array()
	cum.append(0.0)
	var total := 0.0
	for i in dense.size():
		total += dense[i].distance_to(dense[(i + 1) % dense.size()])
		cum.append(total)
	var count := int(round(total / SAMPLE_SPACING))
	ds = total / count
	length = total
	points = PackedVector2Array()
	var j := 0
	for i in count:
		var s := i * ds
		while j < dense.size() - 1 and cum[j + 1] < s:
			j += 1
		var seg_len := cum[j + 1] - cum[j]
		var f := 0.0 if seg_len <= 0.0 else (s - cum[j]) / seg_len
		points.append(dense[j].lerp(dense[(j + 1) % dense.size()], f))
	# 3) Tangents / normals (central differences).
	tangents = PackedVector2Array()
	normals = PackedVector2Array()
	tangents.resize(count)
	normals.resize(count)
	for i in count:
		var tan := (points[(i + 1) % count] - points[(i - 1 + count) % count]).normalized()
		tangents[i] = tan
		normals[i] = Vector2(-tan.y, tan.x)


static func _catmull(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var t2 := t * t
	var t3 := t2 * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3)


# --------------------------------------------------------------------------
# Queries
# --------------------------------------------------------------------------

func wall_distance() -> float:
	return half_width + verge_width


func wrap_s(s: float) -> float:
	return fposmod(s, length)


func point_at(s: float) -> Vector2:
	var f := wrap_s(s) / ds
	var i := int(f) % points.size()
	return points[i].lerp(points[(i + 1) % points.size()], f - floor(f))


func tangent_at(s: float) -> Vector2:
	var f := wrap_s(s) / ds
	var i := int(f) % points.size()
	return tangents[i].lerp(tangents[(i + 1) % points.size()], f - floor(f)).normalized()


func normal_at(s: float) -> Vector2:
	var t := tangent_at(s)
	return Vector2(-t.y, t.x)


## Projects a world position onto the centerline.
## Returns {s, lateral (signed, + = right of travel), closest, index}.
## `hint` is the last known segment index; pass -1 to do a full search.
func project(p: Vector2, hint: int = -1) -> Dictionary:
	var n := points.size()
	var best_d2 := INF
	var best_i := 0
	var best_t := 0.0
	var start := 0
	var count := n
	if hint >= 0:
		start = hint - 24
		count = 49
	for k in count:
		var i := (start + k + n) % n
		var a := points[i]
		var b := points[(i + 1) % n]
		var ab := b - a
		var t := clampf((p - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
		var c := a + ab * t
		var d2 := p.distance_squared_to(c)
		if d2 < best_d2:
			best_d2 = d2
			best_i = i
			best_t = t
	# A local search that lands far away is unreliable: redo it globally.
	if hint >= 0 and best_d2 > pow(wall_distance() + 40.0, 2):
		return project(p, -1)
	var a2 := points[best_i]
	var b2 := points[(best_i + 1) % n]
	var closest := a2.lerp(b2, best_t)
	var seg_dir := (b2 - a2).normalized()
	var nrm := Vector2(-seg_dir.y, seg_dir.x)
	return {
		"s": (best_i + best_t) * ds,
		"lateral": (p - closest).dot(nrm),
		"closest": closest,
		"index": best_i,
	}


func surface_at(p: Vector2, lateral: float) -> int:
	if absf(lateral) > half_width:
		return Surface.OFFTRACK
	for patch in patches:
		var r: float = patch["r"]
		if p.distance_squared_to(patch["pos"]) < r * r:
			return int(patch["type"])
	return Surface.DIRT


func checkpoint_sector(s: float) -> int:
	return int(wrap_s(s) / length * CHECKPOINT_COUNT) % CHECKPOINT_COUNT


## Signed heading change (radians) between s and s + ahead.
func turn_between(s: float, ahead: float) -> float:
	return tangent_at(s).angle_to(tangent_at(s + ahead))


## Max absolute heading change found in the window [s, s+ahead].
func max_turn_ahead(s: float, ahead: float, step: float = 30.0) -> float:
	var base := tangent_at(s)
	var m := 0.0
	var x := step
	while x <= ahead:
		m = maxf(m, absf(base.angle_to(tangent_at(s + x))))
		x += step
	return m


## Start grid slots behind the start line (s = 0), two per row.
func grid_slot(index: int) -> Dictionary:
	var row := index / 2
	var col := index % 2
	var s := length - 34.0 - row * 46.0 - col * 14.0
	var lat := (-0.45 if col == 0 else 0.45) * half_width
	var pos := point_at(s) + normal_at(s) * lat
	return {"pos": pos, "heading": tangent_at(s).angle()}


## Diagnostics used by the self-test: tightest radius and closest approach
## between non-neighbouring parts of the loop.
func diagnostics() -> Dictionary:
	var n := points.size()
	var min_r := INF
	var min_r_at := Vector2.ZERO
	for i in n:
		var a := points[(i - 3 + n) % n]
		var b := points[i]
		var c := points[(i + 3) % n]
		var ang := absf((b - a).angle_to(c - b))
		if ang > 0.0001:
			var r := (a.distance_to(b) + b.distance_to(c)) * 0.5 / ang
			if r < min_r:
				min_r = r
				min_r_at = b
	var min_sep := INF
	var skip := int(ceil(wall_distance() * 3.5 / ds))
	for i in range(0, n, 2):
		for j in range(0, n, 2):
			var dd: int = abs(i - j)
			dd = mini(dd, n - dd)
			if dd <= skip:
				continue
			min_sep = minf(min_sep, points[i].distance_to(points[j]))
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for p in points:
		lo = Vector2(minf(lo.x, p.x), minf(lo.y, p.y))
		hi = Vector2(maxf(hi.x, p.x), maxf(hi.y, p.y))
	return {"length": length, "min_radius": min_r, "min_radius_at": min_r_at, "min_separation": min_sep, "bounds_lo": lo, "bounds_hi": hi}
