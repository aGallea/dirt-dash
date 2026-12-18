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
