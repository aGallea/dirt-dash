class_name AIDriver
extends RefCounted
## CPU driver: look-ahead waypoint steering along the track centerline with a
## wandering racing-line offset, curvature-based corner braking, simple car
## avoidance, opportunistic nitro, and a stuck/reverse recovery.

var skill: float = 0.95            ## 0.85..1.0 — fraction of the car's pace used.
var aggression: float = 0.5        ## Nitro eagerness / braking lateness.
var line_offset: float = 0.0       ## Current racing-line offset (fraction of half width).
var _line_target: float = 0.0
var _line_timer: float = 0.0
var _stuck_time: float = 0.0
var _reverse_time: float = 0.0
var _nitro_cooldown: float = 3.0
var _rng := RandomNumberGenerator.new()
var cruise: bool = false            ## Post-finish cool-down lap at reduced pace.
var _item_held: float = 0.0         ## Seconds the current item has been held.

const ITEM_REACTION := 0.4          ## Seconds before reacting to anything with an item.
const ITEM_GIVE_UP := 12.0          ## Use whatever is held after this long.


func _init(p_skill: float = 0.95, seed_value: int = 0) -> void:
	skill = p_skill
	_rng.seed = seed_value if seed_value != 0 else randi()
	aggression = _rng.randf_range(0.3, 0.9)
	_line_target = _rng.randf_range(-0.35, 0.35)
	line_offset = _line_target


func update(car: Car, race: Node, dt: float) -> void:
	var track: TrackData = race.track
	var spd := car.velocity.length()
	var s := car.track_s

	# --- Wandering racing line --------------------------------------------------
	_line_timer -= dt
	if _line_timer <= 0.0:
		_line_timer = _rng.randf_range(1.5, 4.0)
		_line_target = _rng.randf_range(-0.45, 0.45)
	# Hug the inside of upcoming corners a little.
	var bend := track.turn_between(s, 120.0)
	var inside := clampf(bend * 0.6, -0.4, 0.4)
	line_offset = move_toward(line_offset, clampf(_line_target + inside, -0.55, 0.55), 0.4 * dt)

	# --- Car avoidance ---------------------------------------------------------------
	var avoid := 0.0
	var fwd := car.forward()
	var rgt := car.right()
	var blocked := false
	for other in race.cars:
		if other == car or absf(other.z - car.z) > 16.0:
			continue
		var rel: Vector2 = other.global_position - car.global_position
		var along := rel.dot(fwd)
		var lat := rel.dot(rgt)
		if along > 0.0 and along < 70.0 and absf(lat) < 24.0:
			var push := (24.0 - absf(lat)) / 24.0 * (1.0 - along / 70.0)
			avoid -= signf(lat if absf(lat) > 0.5 else (1.0 if car.car_index % 2 == 0 else -1.0)) * push * 0.9
			if along < 30.0 and other.velocity.length() < spd - 40.0:
				blocked = true

	# --- Steering towards a look-ahead target -----------------------------------------
	var look := 38.0 + spd * 0.32
	var target_s := s + look
	var off := clampf(line_offset + avoid, -0.8, 0.8) * track.half_width
	var target := track.point_at(target_s) + track.normal_at(target_s) * off
	var to_target := target - car.global_position
	var ang := wrapf(to_target.angle() - car.rotation, -PI, PI)
	var steer := clampf(ang * 2.6, -1.0, 1.0)

	# --- Speed control from upcoming curvature ------------------------------------------
	# Slippery tracks: look further ahead and take corners slower.
	var grip := track.grip_hint
	var brake_look := (60.0 + spd * 0.75) / grip
	var turn := track.max_turn_ahead(s, brake_look)
	var pace := car.max_speed * skill * (0.75 if cruise else 1.0)
	var target_speed := lerpf(pace, pace * 0.42 * grip, clampf((turn - 0.25) / (1.6 * grip), 0.0, 1.0))
	if car.surface == TrackData.Surface.ICE:
		target_speed *= 0.9
	target_speed *= 1.0 + (aggression - 0.5) * 0.08
	var throttle := 1.0
	if spd > target_speed + 28.0:
		throttle = -1.0
	elif spd > target_speed:
		throttle = 0.0
	if absf(ang) > 1.1 and spd > 90.0:
		throttle = minf(throttle, 0.0)
	if blocked:
		throttle = minf(throttle, 0.3)

	# --- Stuck recovery: back out with opposite lock ----------------------------------------
	if race.is_racing() and not cruise and not car.airborne:
		if spd < 18.0:
			_stuck_time += dt
		else:
			_stuck_time = maxf(0.0, _stuck_time - dt * 2.0)
		if _stuck_time > 1.1 and _reverse_time <= 0.0:
			_reverse_time = 0.9
			_stuck_time = 0.0
	if _reverse_time > 0.0:
		_reverse_time -= dt
		throttle = -1.0
		steer = -steer

	# --- Nitro on long straights ---------------------------------------------------------------
	_nitro_cooldown -= dt
	var nitro := false
	if not cruise and _nitro_cooldown <= 0.0 and car.nitro_pips > 0 and spd > car.max_speed * 0.55:
		if track.max_turn_ahead(s, 260.0, 40.0) < 0.35 and absf(ang) < 0.2:
			if _rng.randf() < 0.02 + aggression * 0.04:
				nitro = true
				_nitro_cooldown = _rng.randf_range(4.0, 9.0)

	car.in_throttle = throttle
	car.in_steer = steer
	car.in_nitro = nitro
	car.in_fire = _wants_fire(car, race, dt)


## When to use the held item: a rocket at a car close ahead, oil with a car
## close behind, a shield against a rocket coming this way, nitro when the
## pips run low. Anything is used after ITEM_GIVE_UP seconds.
func _wants_fire(car: Car, race: Node, dt: float) -> bool:
	if car.item == ItemIcons.Kind.NONE or cruise:
		_item_held = 0.0
		return false
	_item_held += dt
	if _item_held < ITEM_REACTION:
		return false
	if _item_held > ITEM_GIVE_UP:
		return true
	var len: float = race.track.length
	match car.item:
		ItemIcons.Kind.ROCKET:
			var target := ItemRules.rocket_target(car, race.cars, len)
			return target != null and (target.progress - car.progress) * len < 450.0
		ItemIcons.Kind.OIL:
			for other: Car in race.cars:
				if other == car or other.gone or other.finished:
					continue
				var behind := (car.progress - other.progress) * len
				if behind > 0.0 and behind < 160.0:
					return true
			return false
		ItemIcons.Kind.SHIELD:
			var world: ItemWorld = race.get("items")
			if world == null:
				return false
			for r in world.rockets:
				if int(r["target"]) == car.car_index and (r["pos"] as Vector2).distance_to(car.global_position) < 320.0:
					return true
			return false
		ItemIcons.Kind.NITRO:
			return car.nitro_pips <= 1 and car.nitro_time <= 0.0
	return false
