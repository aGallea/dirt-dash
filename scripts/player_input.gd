class_name PlayerInput
extends RefCounted
## Reads keyboard actions (registered by InputSetup) into a car's inputs.

var prefix: String


func _init(player_num: int) -> void:
	prefix = "p%d_" % player_num


func update(car: Car, _race: Node, _dt: float) -> void:
	car.in_throttle = Input.get_action_strength(prefix + "up") - Input.get_action_strength(prefix + "down")
	car.in_steer = Input.get_action_strength(prefix + "right") - Input.get_action_strength(prefix + "left")
	car.in_nitro = Input.is_action_pressed(prefix + "nitro")
