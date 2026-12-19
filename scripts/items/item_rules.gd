class_name ItemRules
extends RefCounted
## Item rules with no scene behind them: which item a crate gives, where the
## crates sit, which car a rocket chases and how it flies. Tested headless by
## scripts/dev/items_check.gd.

const K := ItemIcons.Kind

const CRATE_RESPAWN := 5.0     ## Seconds before a taken crate comes back.
const PICKUP_R := 17.0         ## Car centre to crate centre for a pickup.
const OIL_LIFE := 12.0         ## Seconds an oil slick stays on the track.
const OIL_R := 15.0            ## Car centre to slick centre for a hit.
const SPIN_TIME := 1.0         ## Seconds a hit car spins with no control.
const SPIN_RATE := 11.0        ## How fast it spins (rad/s, easing out).
const IMMUNE_AFTER := 0.6      ## Grace after a spin or a blocked hit.
const SHIELD_TIME := 6.0
const ROCKET_SPEED := 480.0    ## px/s (a boosting car does about 385).
const ROCKET_LIFE := 4.0
const ROCKET_RANGE := 900.0    ## How far ahead (along the track) a rocket looks for a target.
const ROCKET_HOME := 170.0     ## Closer than this, it steers straight at its target.
const ROCKET_TURN := 9.0       ## Max turn rate (rad/s).
const ROCKET_HIT_R := 16.0     ## Car half-length plus the rocket.

const ROW_FRACTIONS := [0.3, 0.68]
const ROW_LATERALS := [-0.55, 0.0, 0.55]

# Item odds at the front of the pack and at the back; places between blend.
const ODDS_FRONT := {K.OIL: 0.38, K.SHIELD: 0.37, K.ROCKET: 0.13, K.NITRO: 0.12}
const ODDS_BACK := {K.OIL: 0.12, K.SHIELD: 0.08, K.ROCKET: 0.45, K.NITRO: 0.35}


## The item for a car in `place` of `count`, from a uniform number r in [0, 1).
## Leaders mostly get defence, the back of the pack mostly attack and speed.
static func roll(place: int, count: int, r: float) -> int:
	var t := 0.0 if count <= 1 else clampf(float(place - 1) / (count - 1), 0.0, 1.0)
	var acc := 0.0
	var last := K.NITRO
	for kind in [K.OIL, K.SHIELD, K.ROCKET, K.NITRO]:
		acc += lerpf(ODDS_FRONT[kind], ODDS_BACK[kind], t)
		last = kind
		if r < acc:
			return kind
	return last


## Six crate positions: two rows of three across the dirt, each row moved
## forward until it sits on flat, open ground away from jumps, bridges and the
## start line.
static func crate_spots(track: TrackData) -> Array[Vector2]:
	var out: Array[Vector2] = []
	for f: float in ROW_FRACTIONS:
		var s := _row_s(track, track.length * f)
		for lat: float in ROW_LATERALS:
			out.append(track.point_at(s) + track.normal_at(s) * lat * track.half_width)
	return out


static func _row_s(track: TrackData, s0: float) -> float:
	var s := s0
	for i in 200:
		if _row_ok(track, s):
			return track.wrap_s(s)
		s += 12.0
	return track.wrap_s(s0)


static func _row_ok(track: TrackData, s: float) -> bool:
	var sector := track.checkpoint_sector(s)
	if sector == 0 or sector == TrackData.CHECKPOINT_COUNT - 1:
		return false
	for d in [-60.0, -30.0, 0.0, 30.0, 60.0]:
		if track.section_at(s + d) != TrackData.Section.OPEN or absf(track.slope_at(s + d)) > 0.04:
			return false
	for r in track.ramps:
		if absf(track.arc_delta(float(r["s_lip"]), s)) < 140.0:
			return false
	# Not underneath a bridge deck (it would hide the crates).
	var p := track.point_at(s)
	for b in track.bridges:
		var span := fposmod(float(b["s1"]) - float(b["s0"]), track.length)
		var steps := int(span / 12.0) + 1
		for k in steps + 1:
			var q := track.point_at(float(b["s0"]) + span * k / steps)
			if p.distance_to(q) < track.half_width * 2.0 + 30.0:
				return false
	return true


## The nearest car ahead of `shooter` along the track, within range; null if
## none (the leader's rocket just flies down the track).
static func rocket_target(shooter: Car, cars: Array, track_len: float) -> Car:
	var best: Car = null
	var best_d := INF
	for c: Car in cars:
		if c == shooter or c.gone or c.finished:
			continue
		var d := (c.progress - shooter.progress) * track_len
		if d > 0.0 and d <= ROCKET_RANGE and d < best_d:
			best = c
			best_d = d
	return best


## For a rocket with no target: the nearest car close ahead in its path
## (within ROCKET_HOME, inside a 40-degree cone), or null.
static func car_in_path(pos: Vector2, angle: float, cars: Array, skip_index: int) -> Car:
	var dir := Vector2.from_angle(angle)
	var best: Car = null
	var best_d := ROCKET_HOME
	for c: Car in cars:
		if c.car_index == skip_index or c.gone:
			continue
		var rel := c.global_position - pos
		var d := rel.length()
		if d < best_d and d > 0.0 and rel.dot(dir) > d * cos(deg_to_rad(40.0)):
			best = c
			best_d = d
	return best


## One step of rocket flight. `r` holds pos, angle and s_index (a track
## lookup hint). It follows the track, and turns straight at `target`
## (a Vector2, or null) once close: close along the track too, at `target_s`,
## so it never dives at a car on a road crossing above or below.
static func rocket_step(r: Dictionary, target: Variant, track: TrackData, dt: float, target_s: float = -1.0) -> void:
	var pos: Vector2 = r["pos"]
	var proj := track.project(pos, int(r["s_index"]))
	r["s_index"] = proj["index"]
	var s: float = proj["s"]
	var aim: Vector2
	var same_road := target_s < 0.0 or absf(track.arc_delta(s, target_s)) < ROCKET_HOME * 1.5
	if target != null and same_road and pos.distance_to(target) < ROCKET_HOME and _clear_line(track, pos, target, proj["index"]):
		aim = target
	else:
		# Down the track, drifting back toward the middle.
		aim = track.point_at(s + 70.0) + track.normal_at(s + 70.0) * float(proj["lateral"]) * 0.4
	var ang: float = r["angle"]
	ang = rotate_toward(ang, (aim - pos).angle(), ROCKET_TURN * dt)
	r["angle"] = ang
	r["pos"] = pos + Vector2.from_angle(ang) * ROCKET_SPEED * dt
	r["s"] = s


## True when the straight line from `a` to `b` stays on the road: round a
## hairpin it cuts across the inside, and a rocket homing along it would
## fly into the barrier.
static func _clear_line(track: TrackData, a: Vector2, b: Vector2, hint: int) -> bool:
	for f: float in [0.25, 0.5, 0.75]:
		var proj := track.project(a.lerp(b, f), hint)
		if absf(float(proj["lateral"])) > track.wall_distance_at(float(proj["s"])) - 8.0:
			return false
	return true


static func rocket_hits_wall(r: Dictionary, track: TrackData) -> bool:
	var proj := track.project(r["pos"], int(r["s_index"]))
	return absf(float(proj["lateral"])) > track.wall_distance_at(float(proj["s"])) - 3.0
