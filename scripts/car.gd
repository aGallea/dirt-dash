class_name Car
extends Node2D
## Top-down arcade dirt car: physics step, procedural drawing, dust/exhaust FX.
##
## The race manager (race.gd) owns the simulation order: it fills the
## `in_*` input fields (from PlayerInput or AIDriver), then calls
## `physics_step()`, then resolves walls and car-to-car contacts.
## Velocity is split into forward / lateral parts every step; lateral speed is
## bled off by `grip_factor` normally and by `drift_factor` once the car
## breaks loose, which is what makes it slide around dirt corners.

signal boosted(car: Car)
signal landed(car: Car, impact: float)
signal item_used(car: Car, kind: int)   ## FIRE used the held item (ItemIcons.Kind).

# --- Tunables (edit in the Inspector on scenes/Car.tscn, or here) ----------
@export_group("Engine")
@export var acceleration: float = 330.0        ## px/s² of forward thrust.
@export var max_speed: float = 265.0           ## Top speed on packed dirt (px/s).
@export var reverse_speed: float = 110.0       ## Top reverse speed (px/s).
@export var brake_force: float = 560.0         ## Deceleration while braking (px/s²).
@export var rolling_drag: float = 0.45         ## Passive speed loss per second (fraction).

@export_group("Handling")
@export var steer_speed: float = 3.3           ## Max yaw rate (rad/s) at full lock.
@export var grip_factor: float = 9.0           ## Lateral friction while gripping (higher = on rails).
@export var drift_factor: float = 2.4          ## Lateral friction while sliding (lower = longer drifts).
@export var drift_threshold: float = 55.0      ## Lateral speed (px/s) at which the tyres let go.
@export var drift_steer_bonus: float = 1.18    ## Extra yaw authority while sliding.
@export var brake_slide_grip: float = 0.55     ## Grip multiplier when braking hard in a turn (lift-off oversteer).

@export_group("Nitro")
@export var nitro_boost_multiplier: float = 1.45   ## Top speed & thrust multiplier while boosting.
@export var nitro_duration: float = 1.4            ## Seconds per boost.
@export var nitro_max_pips: int = 3                ## Boosts at the start / cap.
@export var nitro_recharge_per_lap: int = 1        ## Pips refilled after each completed lap.

@export_group("Surfaces")
@export var mud_drag_multiplier: float = 3.2       ## Drag multiplier in mud (sand uses 60% of it).
@export var offtrack_drag_multiplier: float = 2.2  ## Drag multiplier on the rough verge.
@export var wall_restitution: float = 0.55         ## Barrier bounciness (0 = dead, 1 = elastic).
@export var wall_friction: float = 0.82            ## Speed kept along the barrier on impact.

@export_group("Hills & Jumps")
@export var gravity: float = 520.0                 ## Downward pull (px/s²) while airborne.
@export var slope_pull: float = 260.0              ## Speed lost going uphill / gained downhill (px/s² per unit slope).
@export var air_steer: float = 0.35                ## Fraction of yaw control kept in the air.
@export var launch_tolerance: float = 14.0         ## Higher = cars stick to small bumps instead of hopping.

const RADIUS := 10.0
const LENGTH := 24.0
const WIDTH := 13.0

# Surface tables, indexed by TrackData.Surface:
#               DIRT  MUD   SAND  OFFTRACK ICE   SNOW
const SURF_GRIP := {0: 1.0, 1: 0.55, 2: 0.7, 3: 0.8, 4: 0.2, 5: 0.78}
const SURF_TOP := {0: 1.0, 1: 0.58, 2: 0.74, 3: 0.68, 4: 0.93, 5: 0.96}

# --- Identity ---------------------------------------------------------------
var car_index: int = 0
var snow_theme: bool = false
var body_color: Color = Color.RED
var is_human: bool = false
var player_num: int = 0          ## 1 or 2 for humans, 0 for CPU.
var driver: RefCounted = null    ## PlayerInput or AIDriver (has update(car, race, dt)).

# Online races
var owner_pid: String = ""       ## Player who owns this car; "" = computer car.
var local: bool = true           ## Simulated on this device (else moved by network states).
var display_name: String = ""    ## Player name shown online; "" = colour name.
var is_you: bool = false         ## The car this device's player drives.
var net_stale: bool = false      ## Remote car with no recent data: drawn faded, no collisions.
var gone: bool = false           ## Its player left mid-race: hidden and ignored.

# --- Inputs (written by driver) ---------------------------------------------
var in_throttle: float = 0.0     ## -1 (brake/reverse) .. 1
var in_steer: float = 0.0        ## -1 (left) .. 1 (right)
var in_nitro: bool = false
var in_fire: bool = false        ## Use the held item (edge triggered).

# --- Items ---------------------------------------------------------------------
var item: int = ItemIcons.Kind.NONE   ## Held item.
var shield_time: float = 0.0     ## Shield up while > 0: blocks one hit.
var spun_time: float = 0.0       ## Spinning out (no control) while > 0.
var _immune_time: float = 0.0    ## Can't be hit again while > 0.
var _spin_dir: float = 1.0
var _fire_was_held: bool = false

# --- Simulation state --------------------------------------------------------
var velocity: Vector2 = Vector2.ZERO
var spin: float = 0.0            ## Extra yaw velocity from impacts (rad/s).
var drifting: bool = false
var slip: float = 0.0            ## 0..1 how hard the car is sliding (for FX/audio).
var surface: int = TrackData.Surface.DIRT
var nitro_pips: int = 3
var nitro_time: float = 0.0
var _nitro_was_held: bool = false
var steer_visual: float = 0.0
var wheel_phase: float = 0.0
var controls_locked: bool = true

# --- Height (pseudo-3D) ----------------------------------------------------------
var z: float = 0.0               ## Height of the car above the base ground plane.
var vz: float = 0.0              ## Vertical speed (px/s, + = up).
var ground_h: float = 0.0        ## Ground height under the car (set by race).
var ground_slope: float = 0.0    ## Slope along the car's heading (set by race).
var airborne: bool = false
var air_time: float = 0.0
var jumps: int = 0               ## Launches this race (stats / self-test).
var on_deck: bool = false        ## Driving on a bridge deck (drawn above the road below).
var in_tunnel: bool = false

# --- Race bookkeeping (managed by race.gd) ------------------------------------
var track_s: float = 0.0
var track_lateral: float = 0.0
var track_index: int = -1
var laps_completed: int = -1     ## -1 until the car first crosses the start line.
var next_checkpoint: int = 0
var progress: float = 0.0
var place: int = 1
var finished: bool = false
var finish_time: float = -1.0
var lap_start_time: float = 0.0
var best_lap: float = INF

# --- FX ------------------------------------------------------------------------
var _dust_light: CPUParticles2D
var _dust_heavy: CPUParticles2D
var _flame: CPUParticles2D
var _last_mark_l: Vector2
var _last_mark_r: Vector2
var _has_marks: bool = false
var _flicker: float = 0.0


func _ready() -> void:
	_dust_light = _make_dust(14, 0.55, Color(0.78, 0.55, 0.36, 0.55))
	_dust_heavy = _make_dust(42, 0.8, Color(0.72, 0.48, 0.3, 0.75))
	_flame = _make_dust(26, 0.25, Color(1.0, 0.7, 0.2, 0.95))
	_flame.initial_velocity_min = 90.0
	_flame.initial_velocity_max = 150.0
	_flame.spread = 10.0
	_flame.scale_amount_min = 2.0
	_flame.scale_amount_max = 3.5
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 0.95, 0.6, 1.0))
	g.set_color(1, Color(1.0, 0.25, 0.05, 0.0))
	_flame.color_ramp = g
	_flame.position = Vector2(-LENGTH * 0.5 - 2.0, 0.0)


func _make_dust(amount: int, lifetime: float, col: Color) -> CPUParticles2D:
	var p := CPUParticles2D.new()
	p.amount = amount
	p.lifetime = lifetime
	p.local_coords = false
	p.emitting = false
	p.position = Vector2(-LENGTH * 0.5 + 2.0, 0.0)
	p.emission_shape = CPUParticles2D.EMISSION_SHAPE_RECTANGLE
	p.emission_rect_extents = Vector2(2.0, WIDTH * 0.5)
	p.direction = Vector2(-1.0, 0.0)
	p.spread = 35.0
	p.gravity = Vector2.ZERO
	p.initial_velocity_min = 20.0
	p.initial_velocity_max = 70.0
	p.damping_min = 60.0
	p.damping_max = 120.0
	p.scale_amount_min = 2.0
	p.scale_amount_max = 4.5
	var g := Gradient.new()
	g.set_color(0, col)
	g.set_color(1, Color(col.r, col.g, col.b, 0.0))
	p.color_ramp = g
	p.z_index = -1
	add_child(p)
	return p


var _base_handling: Array = []

## Scales handling by a track's physics multipliers (TrackData.physics),
## always from the car's own tuned values, so it never compounds.
func apply_track_physics(ph: Dictionary) -> void:
	if _base_handling.is_empty():
		_base_handling = [grip_factor, drift_factor, max_speed, acceleration, rolling_drag, steer_speed]
	grip_factor = _base_handling[0] * float(ph.get("grip", 1.0))
	drift_factor = _base_handling[1] * float(ph.get("drift", 1.0))
	max_speed = _base_handling[2] * float(ph.get("top_speed", 1.0))
	acceleration = _base_handling[3] * float(ph.get("accel", 1.0))
	rolling_drag = _base_handling[4] * float(ph.get("drag", 1.0))
	steer_speed = _base_handling[5] * float(ph.get("steer", 1.0))


func setup(index: int, human: bool, pnum: int) -> void:
	car_index = index
	body_color = GameConfig.CAR_COLORS[index]
	is_human = human
	player_num = pnum
	nitro_pips = nitro_max_pips
	name = "Car_%s" % GameConfig.CAR_NAMES[index]


func forward() -> Vector2:
	return Vector2.RIGHT.rotated(rotation)


func right() -> Vector2:
	return Vector2.DOWN.rotated(rotation)


func speed() -> float:
	return velocity.length()


func is_boosting() -> bool:
	return nitro_time > 0.0


func rear_wheels() -> Array[Vector2]:
	var f := forward()
	var r := right()
	var base := global_position - f * (LENGTH * 0.32)
	return [base - r * (WIDTH * 0.42), base + r * (WIDTH * 0.42)]


func try_nitro() -> bool:
	if nitro_pips <= 0 or nitro_time > 0.0 or controls_locked:
		return false
	nitro_pips -= 1
	nitro_time = nitro_duration
	boosted.emit(self)
	return true


## Takes `kind` into empty hands; false if already holding something.
func give_item(kind: int) -> bool:
	if item != ItemIcons.Kind.NONE or kind == ItemIcons.Kind.NONE:
		return false
	item = kind
	return true


## Uses the held item. Nitro and shield act on the car; the race spawns
## rockets and oil from `item_used`.
func use_item() -> void:
	var kind := item
	if kind == ItemIcons.Kind.NONE:
		return
	item = ItemIcons.Kind.NONE
	match kind:
		ItemIcons.Kind.NITRO:
			nitro_pips = nitro_max_pips
		ItemIcons.Kind.SHIELD:
			shield_time = ItemRules.SHIELD_TIME
	item_used.emit(self, kind)


## A rocket or oil slick hit this car: "blocked" (the shield took it),
## "spun" (spinning out) or "immune" (already spinning, or just recovered).
func take_hit() -> String:
	if spun_time > 0.0 or _immune_time > 0.0:
		return "immune"
	if shield_time > 0.0:
		shield_time = 0.0
		_immune_time = ItemRules.IMMUNE_AFTER
		return "blocked"
	spun_time = ItemRules.SPIN_TIME
	_immune_time = ItemRules.SPIN_TIME + ItemRules.IMMUNE_AFTER
	_spin_dir = -1.0 if in_steer > 0.0 else 1.0
	velocity *= 0.35
	nitro_time = 0.0
	return "spun"


func _item_timers(dt: float) -> void:
	shield_time = maxf(0.0, shield_time - dt)
	_immune_time = maxf(0.0, _immune_time - dt)
	if spun_time > 0.0:
		rotation += _spin_dir * ItemRules.SPIN_RATE * (spun_time / ItemRules.SPIN_TIME) * dt
		spun_time = maxf(0.0, spun_time - dt)


func on_lap_completed() -> void:
	nitro_pips = mini(nitro_max_pips, nitro_pips + nitro_recharge_per_lap)


## One simulation step. `surf` comes from the track lookup done by the race.
func physics_step(dt: float, surf: int) -> void:
	surface = surf
	var no_control := controls_locked or spun_time > 0.0
	var throttle := 0.0 if no_control else in_throttle
	var steer := 0.0 if no_control else in_steer
	if in_fire and not _fire_was_held and not controls_locked:
		use_item()
	_fire_was_held = in_fire
	_item_timers(dt)

	# Nitro is edge triggered so holding the key fires a single boost.
	if in_nitro and not _nitro_was_held:
		try_nitro()
	_nitro_was_held = in_nitro
	if nitro_time > 0.0:
		nitro_time = maxf(0.0, nitro_time - dt)

	var fwd_dir := forward()
	var right_dir := right()
	var fwd_speed := velocity.dot(fwd_dir)
	var lat_speed := velocity.dot(right_dir)

	if airborne:
		# Ballistic: keep momentum, only a little yaw control, no grip or throttle.
		rotation += (steer * steer_speed * air_steer * clampf(absf(fwd_speed) / 85.0, 0.0, 1.0) + spin) * dt
		spin *= pow(0.3, dt)
		position += velocity * dt
		steer_visual = lerpf(steer_visual, steer * 0.55, 1.0 - exp(-14.0 * dt))
		wheel_phase = fposmod(wheel_phase + fwd_speed * dt * 0.4, 4.0)
		slip = 0.0
		return

	var boost := nitro_boost_multiplier if is_boosting() else 1.0
	var top: float = max_speed * float(SURF_TOP[surf]) * boost
	var drag_mult := 1.0
	match surf:
		TrackData.Surface.MUD: drag_mult = mud_drag_multiplier
		TrackData.Surface.SAND: drag_mult = 1.0 + (mud_drag_multiplier - 1.0) * 0.6
		TrackData.Surface.OFFTRACK: drag_mult = offtrack_drag_multiplier
		TrackData.Surface.ICE: drag_mult = 0.5

	# --- Longitudinal ---------------------------------------------------------
	if throttle > 0.0:
		if fwd_speed < -5.0:
			fwd_speed = minf(fwd_speed + brake_force * dt, 0.0)
		elif fwd_speed < top:
			var headroom := 1.0 - 0.55 * pow(clampf(fwd_speed / top, 0.0, 1.0), 2.0)
			fwd_speed = minf(fwd_speed + acceleration * boost * throttle * headroom * dt, top)
	elif throttle < 0.0:
		if fwd_speed > 5.0:
			fwd_speed = maxf(fwd_speed - brake_force * -throttle * dt, 0.0)
		else:
			fwd_speed = maxf(fwd_speed - acceleration * 0.6 * -throttle * dt, -reverse_speed * float(SURF_TOP[surf]))
	if is_boosting() and fwd_speed < top:
		fwd_speed = minf(fwd_speed + acceleration * 0.6 * dt, top)  # boost pushes even off-throttle
	fwd_speed -= fwd_speed * rolling_drag * drag_mult * dt
	fwd_speed -= ground_slope * slope_pull * dt   # hills: slower up, faster down
	if fwd_speed > top:  # e.g. boost ended or drove into mud: bleed down quickly
		fwd_speed = move_toward(fwd_speed, top, 380.0 * dt)

	# --- Steering ---------------------------------------------------------------
	var speed_factor := clampf(absf(fwd_speed) / 85.0, 0.0, 1.0)
	var high_speed_damp := 1.0 - 0.28 * clampf(absf(fwd_speed) / max_speed, 0.0, 1.0)
	var yaw := steer * steer_speed * speed_factor * high_speed_damp
	if drifting:
		yaw *= drift_steer_bonus
	if fwd_speed < 0.0:
		yaw = -yaw
	rotation += (yaw + spin) * dt
	spin = move_toward(spin * pow(0.02, dt), 0.0, 0.5 * dt)

	# --- Lateral grip / drift -------------------------------------------------------
	var grip_mult: float = SURF_GRIP[surf]
	if throttle < -0.2 and fwd_speed > 120.0 and absf(steer) > 0.3:
		grip_mult *= brake_slide_grip
	var abs_lat := absf(lat_speed)
	if drifting:
		if abs_lat < drift_threshold * 0.45:
			drifting = false
	elif abs_lat > drift_threshold:
		drifting = true
	var friction := (drift_factor if drifting else grip_factor) * grip_mult
	lat_speed *= exp(-friction * dt)
	# Sliding sideways scrubs a little forward speed too.
	fwd_speed -= signf(fwd_speed) * minf(absf(fwd_speed), abs_lat * 0.35 * dt)
	slip = clampf(abs_lat / 160.0, 0.0, 1.0)

	# Re-read directions after rotation so the old velocity turns into slide.
	fwd_dir = forward()
	right_dir = right()
	velocity = fwd_dir * fwd_speed + right_dir * lat_speed
	position += velocity * dt

	# Visual state
	steer_visual = lerpf(steer_visual, steer * 0.55, 1.0 - exp(-14.0 * dt))
	wheel_phase = fposmod(wheel_phase + fwd_speed * dt * 0.25, 4.0)


## Vertical motion against the ground height under the car. Grounded cars
## follow the ground; when the ground falls away faster than gravity could
## pull the car down (a crest or a ramp lip at speed) the car launches.
func vertical_step(dt: float, ground: float) -> void:
	ground_h = ground
	if airborne:
		air_time += dt
		vz -= gravity * dt
		z += vz * dt
		if z <= ground:
			var impact := -vz
			z = ground
			vz = 0.0
			airborne = false
			if air_time > 0.12:
				landed.emit(self, impact)
				# Hard landings scrub speed, and a crooked landing kicks the tail out.
				velocity *= clampf(1.0 - impact / 2200.0, 0.8, 1.0)
		return
	var follow_vz := (ground - z) / dt
	if vz > 25.0 and follow_vz < vz - gravity * dt - launch_tolerance:
		airborne = true
		air_time = 0.0
		jumps += 1
		vz -= gravity * dt
		z += vz * dt
		if z < ground:
			z = ground
		return
	z = ground
	vz = follow_vz


## Height above the ground under the car (for shadow + scale).
func air_height() -> float:
	return maxf(0.0, z - ground_h)


## Called by race after collisions: updates particles and lays persistent marks.
func update_fx(skids: SkidLayer) -> void:
	var spd := speed()
	# Pseudo-3D: higher cars are drawn bigger (closer to the camera).
	scale = Vector2.ONE * (1.0 + z / 160.0)
	if airborne:
		_dust_light.emitting = false
		_dust_heavy.emitting = false
		_flame.emitting = is_boosting()
		_has_marks = false   # don't join marks across a jump
		return
	var soft := surface == TrackData.Surface.MUD or surface == TrackData.Surface.SAND or surface == TrackData.Surface.SNOW
	_dust_light.emitting = spd > 40.0 and not soft and surface != TrackData.Surface.ICE
	_dust_heavy.emitting = (spd > 30.0 and (drifting or soft or surface == TrackData.Surface.OFFTRACK)) or (is_boosting() and spd > 20.0)
	_dust_heavy.initial_velocity_max = 70.0 + slip * 90.0 + (60.0 if is_boosting() else 0.0)
	if surface == TrackData.Surface.SNOW or surface == TrackData.Surface.ICE or (surface == TrackData.Surface.OFFTRACK and snow_theme):
		_dust_heavy.color_ramp.set_color(0, Color(0.96, 0.98, 1.0, 0.85))
	elif soft:
		_dust_heavy.color_ramp.set_color(0, Color(0.36, 0.24, 0.13, 0.85) if surface == TrackData.Surface.MUD else Color(0.93, 0.82, 0.55, 0.8))
	else:
		_dust_heavy.color_ramp.set_color(0, Color(0.72, 0.48, 0.3, 0.75))
	_flame.emitting = is_boosting()

	if skids == null:
		return
	var wheels := rear_wheels()
	if not _has_marks:
		_last_mark_l = wheels[0]
		_last_mark_r = wheels[1]
		_has_marks = true
		return
	if wheels[0].distance_squared_to(_last_mark_l) < 9.0:
		return
	var col := Color(0.32, 0.16, 0.08, 0.06)  # faint dirt ruts while just driving
	var w := 2.5
	if surface == TrackData.Surface.MUD:
		col = Color(0.2, 0.12, 0.05, 0.32)
		w = 3.5
	elif surface == TrackData.Surface.SAND:
		col = Color(0.55, 0.42, 0.22, 0.25)
		w = 3.5
	elif surface == TrackData.Surface.OFFTRACK:
		col = Color(0.35, 0.28, 0.15, 0.14)
	elif surface == TrackData.Surface.SNOW:
		col = Color(0.45, 0.52, 0.62, 0.12)
		w = 3.5
	elif surface == TrackData.Surface.ICE:
		col = Color(1.0, 1.0, 1.0, 0.1)
		w = 1.5
	if drifting or (in_throttle < -0.2 and speed() > 90.0):
		if surface == TrackData.Surface.ICE or surface == TrackData.Surface.SNOW:
			col = Color(0.3, 0.38, 0.5, 0.1 + slip * 0.2)
		else:
			col = Color(0.16, 0.08, 0.04, 0.16 + slip * 0.3)
		w = 3.0
	if speed() > 8.0:
		skids.add_mark(_last_mark_l, wheels[0], col, w)
		skids.add_mark(_last_mark_r, wheels[1], col, w)
	_last_mark_l = wheels[0]
	_last_mark_r = wheels[1]


func _process(delta: float) -> void:
	_flicker += delta * 40.0
	# Spinning out: flash.
	self_modulate.a = 0.4 if spun_time > 0.0 and sin(_flicker * 0.6) > 0.0 else 1.0
	queue_redraw()


# --------------------------------------------------------------------------
# Drawing (local space, car faces +X)
# --------------------------------------------------------------------------

func _draw() -> void:
	var hl := LENGTH * 0.5
	var hw := WIDTH * 0.5
	var dark := body_color.darkened(0.45)
	var light := body_color.lightened(0.35)

	# Drop shadow: offset down-right in world space, further and fainter in the air.
	var air := air_height()
	var shadow_off := (Vector2(2.5, 3.0) + Vector2(0.45, 0.7) * air).rotated(-rotation) / scale.x
	var shadow_scale := 1.0 / (1.0 + z / 160.0) * (1.0 + (z - air) / 160.0)
	draw_set_transform(shadow_off, 0.0, Vector2.ONE * shadow_scale)
	draw_rect(Rect2(-hl, -hw - 1.0, LENGTH, WIDTH + 2.0), Color(0, 0, 0, clampf(0.34 - air * 0.003, 0.15, 0.34)))
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

	# Wheels: rear fixed, front steered. Tread stripes scroll with wheel_phase.
	var wheel_size := Vector2(7.0, 3.6)
	for wpos in [Vector2(-hl * 0.62, -hw - 0.6), Vector2(-hl * 0.62, hw + 0.6)]:
		_draw_wheel(wpos, 0.0, wheel_size)
	for wpos in [Vector2(hl * 0.55, -hw - 0.6), Vector2(hl * 0.55, hw + 0.6)]:
		_draw_wheel(wpos, steer_visual, wheel_size)

	# Nitro flame
	if is_boosting():
		var f := 0.75 + 0.25 * sin(_flicker) + randf() * 0.2
		var tail := Vector2(-hl - 6.0 - 10.0 * f, 0.0)
		draw_colored_polygon(PackedVector2Array([Vector2(-hl, -3.5), tail, Vector2(-hl, 3.5)]), Color(1.0, 0.45, 0.08, 0.9))
		draw_colored_polygon(PackedVector2Array([Vector2(-hl, -2.0), Vector2(-hl - 4.0 - 6.0 * f, 0.0), Vector2(-hl, 2.0)]), Color(1.0, 0.95, 0.55, 1.0))

	# Chassis with darker side pods and bevelled nose
	var body := PackedVector2Array([
		Vector2(-hl, -hw), Vector2(hl - 4.0, -hw), Vector2(hl, -hw + 3.0),
		Vector2(hl, hw - 3.0), Vector2(hl - 4.0, hw), Vector2(-hl, hw)])
	draw_colored_polygon(body, dark)
	var top := PackedVector2Array([
		Vector2(-hl + 1.0, -hw + 1.6), Vector2(hl - 4.5, -hw + 1.6), Vector2(hl - 1.2, -hw + 3.8),
		Vector2(hl - 1.2, hw - 3.8), Vector2(hl - 4.5, hw - 1.6), Vector2(-hl + 1.0, hw - 1.6)])
	draw_colored_polygon(top, body_color)
	# Highlight stripe (light from top-left)
	draw_rect(Rect2(-hl + 2.0, -hw + 1.8, LENGTH - 7.0, 1.6), light)
	# Racing stripe
	draw_rect(Rect2(-hl + 1.0, -1.0, LENGTH - 3.0, 2.0), Color(1, 1, 1, 0.55))
	# Windshield + roof + rear window
	draw_colored_polygon(PackedVector2Array([
		Vector2(1.0, -hw + 2.4), Vector2(5.5, -hw + 3.2), Vector2(5.5, hw - 3.2), Vector2(1.0, hw - 2.4)]),
		Color(0.16, 0.22, 0.3))
	draw_line(Vector2(4.6, -hw + 3.6), Vector2(4.6, -1.0), Color(0.6, 0.8, 1.0, 0.7), 1.0)
	draw_rect(Rect2(-5.0, -hw + 2.4, 6.0, WIDTH - 4.8), body_color.lightened(0.12))
	draw_rect(Rect2(-7.0, -hw + 2.8, 2.0, WIDTH - 5.6), Color(0.12, 0.16, 0.22))
	# Rear wing
	draw_rect(Rect2(-hl - 1.0, -hw - 0.5, 2.6, WIDTH + 1.0), dark.darkened(0.3))
	# Shield bubble (blinks in its last 1.5 s).
	if shield_time > 0.0 and (shield_time > 1.5 or sin(_flicker * 0.5) > -0.3):
		var pulse := 1.0 + 0.06 * sin(_flicker * 0.25)
		draw_circle(Vector2.ZERO, 17.0 * pulse, Color(0.3, 0.7, 1.0, 0.2), true, -1.0, true)
		draw_arc(Vector2.ZERO, 17.0 * pulse, 0.0, TAU, 32, Color(0.55, 0.85, 1.0, 0.85), 1.8, true)
		draw_arc(Vector2.ZERO, 13.5 * pulse, PI * 1.1, PI * 1.45, 8, Color(1, 1, 1, 0.7), 1.5, true)
	# Player marker
	if is_human:
		var c := Color.WHITE
		draw_circle(Vector2(-2.0, 0.0), 2.4, c)
		draw_circle(Vector2(-2.0, 0.0), 1.4, Color(0.1, 0.1, 0.1) if player_num == 1 else body_color)


func _draw_wheel(pos: Vector2, ang: float, size: Vector2) -> void:
	draw_set_transform(pos, ang, Vector2.ONE)
	draw_rect(Rect2(-size * 0.5, size), Color(0.08, 0.08, 0.08))
	var x := -size.x * 0.5 + fposmod(wheel_phase, 2.0)
	while x < size.x * 0.5:
		draw_line(Vector2(x, -size.y * 0.5), Vector2(x, size.y * 0.5), Color(0.3, 0.3, 0.3), 1.0)
		x += 2.0
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
