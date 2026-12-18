class_name TouchSteer
extends RefCounted
## Turns touch steering controls into a car's `in_steer` (-1 left .. 1 right;
## positive turns the car clockwise on screen).

## Wheel rotation (radians) that gives full lock (the wheel picture turns this far).
const WHEEL_MAX := deg_to_rad(120.0)
## Wheel steering is a sideways thumb slide from where the thumb landed:
## this far (canvas px, ~2 cm on a phone) is full lock...
const SLIDE_RANGE := 120.0
## ...and wobbles smaller than this are ignored.
const SLIDE_DEAD_ZONE := 8.0
## >1 makes small slides gentle, for fine corrections.
const SLIDE_CURVE := 1.5
## Stick deflection (0..1) below which the stick is ignored.
const STICK_DEAD_ZONE := 0.25
## Steering per radian of heading error: full lock from ~29° off target.
const STICK_GAIN := 2.0
## Within this angle of "straight behind", keep turning the way we already were
## so the car doesn't flip-flop between left and right each tick.
const STICK_BEHIND := 0.35


## Wheel: how far the wheel has been turned from centre (clockwise positive).
static func wheel_steer(swept: float) -> float:
	return clampf(swept / WHEEL_MAX, -1.0, 1.0)


## Wheel by slide: sideways distance from the landing spot -> -1..1, gentle
## near the middle and full lock at SLIDE_RANGE.
static func slide_steer(dx: float) -> float:
	var t := clampf((absf(dx) - SLIDE_DEAD_ZONE) / (SLIDE_RANGE - SLIDE_DEAD_ZONE), 0.0, 1.0)
	return signf(dx) * pow(t, SLIDE_CURVE)


## Stick: "point where you want to go". `stick` is the deflection in screen
## space (-1..1 per axis, y down), `heading` the car's rotation, `prev_steer`
## last tick's steering.
static func stick_steer(stick: Vector2, heading: float, prev_steer: float = 0.0) -> float:
	if stick.length() < STICK_DEAD_ZONE:
		return 0.0
	var diff := wrapf(stick.angle() - heading, -PI, PI)
	if absf(diff) > PI - STICK_BEHIND and prev_steer != 0.0:
		return signf(prev_steer)
	return clampf(diff * STICK_GAIN, -1.0, 1.0)
