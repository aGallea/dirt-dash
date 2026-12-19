extends SceneTree
## Dev tool: renders a track file to a PNG and prints its geometry numbers,
## for designing tracks. Needs a window (not --headless) to render.
## Run: godot --path . --resolution 1280x720 -s res://scripts/dev/track_preview.gd -- tracks/x.json out.png


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2:
		print("usage: -- <track.json> <out.png>")
		quit(1)
		return
	var t := TrackData.load_from_file("res://" + args[0])
	var d := t.diagnostics()
	print("%s: len=%.0f min_radius=%.1f at %s (need > %.0f) min_sep=%.1f at %s (need > %.0f) ramps=%d bridges=%d tunnels=%d" % [
		t.name, d["length"], d["min_radius"], d["min_radius_at"], t.wall_distance(), d["min_separation"],
		d.get("min_separation_at", "?"), t.wall_distance() * 2.0 + 10.0, t.ramps.size(), t.bridges.size(), t.tunnels.size()])
	root.size = Vector2i(1280, 720)
	for which in [TrackRenderer.Layer.GROUND, TrackRenderer.Layer.OVERLAY]:
		var r := TrackRenderer.new()
		r.z_index = 0 if which == TrackRenderer.Layer.GROUND else 5
		root.add_child(r)
		r.setup(t, which)
	# Crates and the starting grid, so their spots can be judged too.
	var marks := Node2D.new()
	marks.z_index = 10
	root.add_child(marks)
	marks.draw.connect(func() -> void:
		for p in ItemRules.crate_spots(t):
			ItemIcons.draw_crate(marks, p, 16.0)
		for i in 8:
			var s := t.length * i / TrackData.CHECKPOINT_COUNT
			marks.draw_circle(t.point_at(s), 4.0, Color(0, 1, 1, 0.8))
		for i in 10:
			marks.draw_circle(t.grid_slot(i)["pos"], 3.0, Color.WHITE))
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(args[1])
	quit()
