extends SceneTree
## Dev check: touch steering math and touch controls.
## Run: godot --headless --path . -s res://scripts/dev/touch_check.gd

var _fails := 0
var _count := 0


func _initialize() -> void:
	_steer_math()
	print("[touch_check] %d checks, %d failed" % [_count, _fails])
	print("[touch_check] ", "PASS" if _fails == 0 else "FAIL")
	quit(0 if _fails == 0 else 1)


func check(ok: bool, what: String) -> void:
	_count += 1
	if not ok:
		_fails += 1
		print("[touch_check] FAILED: ", what)


func _steer_math() -> void:
	check(is_equal_approx(TouchSteer.wheel_steer(0.0), 0.0), "wheel centre")
	check(is_equal_approx(TouchSteer.wheel_steer(deg_to_rad(60)), 0.5), "wheel half right")
	check(is_equal_approx(TouchSteer.wheel_steer(deg_to_rad(-300)), -1.0), "wheel clamps")
	check(TouchSteer.stick_steer(Vector2(0.1, 0.1), 0.0) == 0.0, "stick dead zone")
	check(is_equal_approx(TouchSteer.stick_steer(Vector2(1, 0), 0.0), 0.0), "stick ahead")
	check(TouchSteer.stick_steer(Vector2(0, 1), 0.0) > 0.99, "stick screen-down from heading right = turn right")
	check(TouchSteer.stick_steer(Vector2(0, -1), 0.0) < -0.99, "stick screen-up = turn left")
	check(TouchSteer.stick_steer(Vector2(1, 0), PI / 2) < -0.99, "car facing down, stick right = turn left")
	check(TouchSteer.stick_steer(Vector2(-1, 0.01), 0.0, -1.0) < -0.99, "behind: keeps previous side (left)")
	check(TouchSteer.stick_steer(Vector2(-1, -0.01), 0.0, 1.0) > 0.99, "behind: keeps previous side (right)")
