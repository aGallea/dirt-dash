class_name InputSetup
extends RefCounted
## Registers the keyboard InputMap at runtime so project.godot stays tiny and
## both players' layouts live in one readable place.

static func setup() -> void:
	_bind("p1_up", [KEY_W])
	_bind("p1_down", [KEY_S])
	_bind("p1_left", [KEY_A])
	_bind("p1_right", [KEY_D])
	_bind("p1_nitro", [KEY_SPACE], [[KEY_SHIFT, KEY_LOCATION_LEFT]])
	_bind("p1_fire", [KEY_E])
	_bind("p2_up", [KEY_UP])
	_bind("p2_down", [KEY_DOWN])
	_bind("p2_left", [KEY_LEFT])
	_bind("p2_right", [KEY_RIGHT])
	_bind("p2_nitro", [KEY_ENTER, KEY_KP_ENTER], [[KEY_SHIFT, KEY_LOCATION_RIGHT]])
	_bind("p2_fire", [KEY_SLASH], [[KEY_CTRL, KEY_LOCATION_RIGHT]])
	_bind("toggle_mute", [KEY_M])
	_bind("back_to_menu", [KEY_ESCAPE])


static func _bind(action: String, keys: Array, located: Array = []) -> void:
	if InputMap.has_action(action):
		InputMap.action_erase_events(action)
	else:
		InputMap.add_action(action, 0.2)
	for k in keys:
		var ev := InputEventKey.new()
		ev.physical_keycode = k
		InputMap.action_add_event(action, ev)
	for pair in located:
		var ev2 := InputEventKey.new()
		ev2.physical_keycode = pair[0]
		ev2.location = pair[1]
		InputMap.action_add_event(action, ev2)
