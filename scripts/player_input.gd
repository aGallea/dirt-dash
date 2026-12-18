class_name PlayerInput
extends RefCounted
## Reads keyboard actions (registered by InputSetup), plus the on-screen touch
## controls for player 1, into a car's inputs.

var prefix: String
var touch: TouchControls


func _init(player_num: int, touch_controls: TouchControls = null) -> void:
	prefix = "p%d_" % player_num
	touch = touch_controls


func update(car: Car, _race: Node, dt: float) -> void:
	var throttle := Input.get_action_strength(prefix + "up") - Input.get_action_strength(prefix + "down")
	var steer := Input.get_action_strength(prefix + "right") - Input.get_action_strength(prefix + "left")
	var nitro := Input.is_action_pressed(prefix + "nitro")
	if touch != null:
		throttle = clampf(throttle + touch.throttle, -1.0, 1.0)
		if steer == 0.0:
			if touch.steer_mode == "stick":
				steer = TouchSteer.stick_steer(touch.stick, car.rotation, car.in_steer)
			else:
				steer = TouchSteer.ease_wheel(car.in_steer, TouchSteer.wheel_steer(touch.wheel_swept), dt)
		nitro = nitro or touch.nitro
	car.in_throttle = throttle
	car.in_steer = steer
	car.in_nitro = nitro
