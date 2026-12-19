extends SceneTree
## Dev tool: validates track geometry.
## Run: godot --headless --path . -s res://scripts/dev/track_check.gd

func _init() -> void:
	var ok := true
	for path in GameConfig.TRACKS:
		var t := TrackData.load_from_file(path)
		var d := t.diagnostics()
		var need_r := t.wall_distance()
		var need_sep := t.wall_distance() * 2.0 + 10.0
		print("%s: len=%.0f min_radius=%.1f at %s (need > %.0f) min_sep=%.1f (need > %.0f) bounds=%s..%s" % [
			t.name, d["length"], d["min_radius"], d["min_radius_at"], need_r, d["min_separation"], need_sep, d["bounds_lo"], d["bounds_hi"]])
		if d["min_radius"] <= need_r or d["min_separation"] <= need_sep:
			ok = false
		if not _grid_of_ten_ok(t):
			ok = false
	if not _physics_ok():
		ok = false
	print("TRACK CHECK: ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


## Online races put up to 10 cars on the grid: every slot must be on the dirt,
## behind the line (last sector or the line's own), and not overlapping another.
func _grid_of_ten_ok(t: TrackData) -> bool:
	var ok := true
	var slots: Array[Vector2] = []
	for i in 10:
		var pos: Vector2 = t.grid_slot(i)["pos"]
		var proj := t.project(pos)
		var sector := t.checkpoint_sector(float(proj["s"]))
		if absf(float(proj["lateral"])) > t.half_width - 10.0:
			print("   %s grid slot %d off the dirt (lateral %.1f)" % [t.name, i, proj["lateral"]])
			ok = false
		if sector != 0 and sector != TrackData.CHECKPOINT_COUNT - 1:
			print("   %s grid slot %d in sector %d" % [t.name, i, sector])
			ok = false
		for other in slots:
			if other.distance_to(pos) < 20.0:
				print("   %s grid slot %d overlaps another" % [t.name, i])
				ok = false
		slots.append(pos)
	print("%s: grid of 10 %s" % [t.name, "ok" if ok else "FAIL"])
	return ok


## A track's "physics" block scales the cars' handling on that track; missing
## or silly values fall back to safe ones.
func _physics_ok() -> bool:
	var ok := true
	var fail := func(what: String) -> void:
		print("   physics: FAIL ", what)
		ok = false
	var t := TrackData.new()
	t._init_from_dict({"points": [[100, 100], [600, 100], [600, 500], [100, 500]],
		"physics": {"grip": 0.8, "drift": 1.2, "top_speed": 1.1, "accel": 0.9, "drag": 1.3, "steer": 1.05, "bogus": 9}})
	var ph := t.physics
	if not (is_equal_approx(ph["grip"], 0.8) and is_equal_approx(ph["drift"], 1.2) and is_equal_approx(ph["top_speed"], 1.1)
			and is_equal_approx(ph["accel"], 0.9) and is_equal_approx(ph["drag"], 1.3) and is_equal_approx(ph["steer"], 1.05)):
		fail.call("values not read: %s" % ph)
	if ph.has("bogus"):
		fail.call("unknown keys kept")
	var plain := TrackData.new()
	plain._init_from_dict({"points": [[100, 100], [600, 100], [600, 500], [100, 500]]})
	for k in TrackData.PHYSICS_KEYS:
		if not is_equal_approx(float(plain.physics[k]), 1.0):
			fail.call("no block should mean 1.0 for %s" % k)
	var wild := TrackData.new()
	wild._init_from_dict({"points": [[100, 100], [600, 100], [600, 500], [100, 500]],
		"physics": {"grip": 0.01, "top_speed": 50, "drift": "fast"}})
	if wild.physics["grip"] < 0.5 or wild.physics["top_speed"] > 1.5 or not is_equal_approx(wild.physics["drift"], 1.0):
		fail.call("values not kept in range: %s" % wild.physics)
	# Applied to a car: handling exports scale, from the car's own defaults.
	var car := Car.new()
	var base := [car.grip_factor, car.drift_factor, car.max_speed, car.acceleration, car.rolling_drag, car.steer_speed]
	car.apply_track_physics(ph)
	var got := [car.grip_factor, car.drift_factor, car.max_speed, car.acceleration, car.rolling_drag, car.steer_speed]
	var want := [base[0] * 0.8, base[1] * 1.2, base[2] * 1.1, base[3] * 0.9, base[4] * 1.3, base[5] * 1.05]
	for i in want.size():
		if not is_equal_approx(got[i], want[i]):
			fail.call("car value %d is %.3f, want %.3f" % [i, got[i], want[i]])
	car.apply_track_physics(ph)
	if not is_equal_approx(car.grip_factor, base[0] * 0.8):
		fail.call("applying twice compounds")
	car.free()
	# The computer drivers corner slower on low-grip tracks.
	if not t.grip_hint < plain.grip_hint:
		fail.call("grip_hint doesn't follow the physics grip")
	# Every shipped track's block is in range.
	for path in GameConfig.TRACKS:
		var tr := TrackData.load_from_file(path)
		for k in TrackData.PHYSICS_KEYS:
			var v := float(tr.physics[k])
			if v < 0.5 or v > 1.5:
				fail.call("%s %s = %.2f" % [tr.name, k, v])
	print("physics block: ", "ok" if ok else "FAIL")
	return ok
