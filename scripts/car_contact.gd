class_name CarContact
extends RefCounted
## Car-to-car contact maths, shared by offline races (both cars here) and
## online races (one car here, the other on another device).

const RESTITUTION := 0.55


## Contact between car a and car b. Pushes and velocity changes are for each
## car; "strength" is the closing speed (0 when the cars are already parting).
static func collide_pair(a_pos: Vector2, a_vel: Vector2, a_fwd: Vector2,
		b_pos: Vector2, b_vel: Vector2, b_fwd: Vector2) -> Dictionary:
	var none := {"hit": false}
	var min_d := Car.RADIUS * 2.0
	var d := b_pos - a_pos
	var dist := d.length()
	if dist >= min_d or dist < 0.001:
		return none
	var n := d / dist
	var overlap := min_d - dist
	var res := {
		"hit": true, "normal": n,
		"push_a": -n * overlap * 0.5, "push_b": n * overlap * 0.5,
		"dv_a": Vector2.ZERO, "dv_b": Vector2.ZERO,
		"spin_a": 0.0, "spin_b": 0.0, "strength": 0.0,
	}
	var rel := (b_vel - a_vel).dot(n)
	if rel >= 0.0:
		return res
	var impulse := -(1.0 + RESTITUTION) * rel * 0.5
	res["dv_a"] = -n * impulse
	res["dv_b"] = n * impulse
	# Off-centre hits spin the cars.
	res["spin_a"] = clampf(a_fwd.cross(n) * -rel * 0.01, -2.5, 2.5)
	res["spin_b"] = clampf(b_fwd.cross(-n) * -rel * 0.01, -2.5, 2.5)
	res["strength"] = -rel
	return res
