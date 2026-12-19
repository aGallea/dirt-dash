class_name PlayerInput
extends RefCounted
## Reads keyboard actions (registered by InputSetup), plus the on-screen touch
## controls for player 1, into a car's inputs. With one player on the
## keyboard (`solo`), player 2's keys (arrows, Enter) drive the same car.

var prefix: String
var touch: TouchControls
var solo: bool


func _init(player_num: int, touch_controls: TouchControls = null, solo_player: bool = false) -> void:
	prefix = "p%d_" % player_num
	touch = touch_controls
	solo = solo_player


func update(car: Car, _race: Node, dt: float) -> void:
	var throttle := _axis("up", "down")
	var steer := _axis("right", "left")
	var nitro := _held("nitro")
	var fire := _held("fire")
	if touch != null:
		throttle = clampf(throttle + touch.throttle, -1.0, 1.0)
		if steer == 0.0:
			if touch.steer_mode == "stick":
				steer = TouchSteer.stick_steer(touch.stick, car.rotation, car.in_steer)
			else:
				steer = TouchSteer.ease_wheel(car.in_steer, TouchSteer.wheel_steer(touch.wheel_swept), dt)
		nitro = nitro or touch.nitro
		fire = fire or touch.fire
		touch.item_kind = car.item
	car.in_throttle = throttle
	car.in_steer = steer
	car.in_nitro = nitro
	car.in_fire = fire


func _strength(action: String) -> float:
	var v := Input.get_action_strength(prefix + action)
	if solo:
		v = maxf(v, Input.get_action_strength("p2_" + action))
	return v


func _axis(positive: String, negative: String) -> float:
	return _strength(positive) - _strength(negative)


func _held(action: String) -> bool:
	return _strength(action) > 0.0
