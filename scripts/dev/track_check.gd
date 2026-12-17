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
	print("TRACK CHECK: ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)
