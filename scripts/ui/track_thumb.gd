class_name TrackThumb
extends Control
## A small drawn map of a track for the menu, in the track's own colours:
## the road, its bridges drawn over the road below, and the start line.
## The menu panel covers most of the attract race behind it, so this is
## how the player sees the layout they are picking.

var track: TrackData


func show_track(t: TrackData) -> void:
	track = t
	queue_redraw()


func _draw() -> void:
	if track == null:
		return
	var pal: Dictionary = TrackRenderer.PALETTES.get(track.theme, TrackRenderer.PALETTES["dirt"])
	draw_rect(Rect2(Vector2.ZERO, size), track.background)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.35), false, 2.0)
	# The whole playfield (1280x720) scaled into the box, keeping its shape.
	var field := Vector2(1280, 720)
	var sc := minf(size.x / field.x, size.y / field.y)
	var off := (size - field * sc) * 0.5
	var pts := PackedVector2Array()
	for p in track.points:
		pts.append(off + p * sc)
	pts.append(pts[0])
	var road := maxf(track.half_width * 2.0 * sc, 4.0)
	draw_polyline(pts, pal["barrier_dark"], road + 3.0, true)
	draw_polyline(pts, pal["track"], road, true)
	# Bridges again on top, so the deck visibly passes over the road below.
	for b: Dictionary in track.bridges:
		var deck := PackedVector2Array()
		var span := fposmod(float(b["s1"]) - float(b["s0"]), track.length)
		var d := 0.0
		while d <= span:
			deck.append(off + track.point_at(float(b["s0"]) + d) * sc)
			d += 8.0
		if deck.size() > 1:
			draw_polyline(deck, Color(0, 0, 0, 0.55), road + 5.0)
			draw_polyline(deck, pal["plank"], road)
	# Start line: a short black and white bar across the road.
	var p0 := off + track.point_at(0.0) * sc
	var n0 := track.normal_at(0.0) * (road * 0.5 + 1.0)
	draw_line(p0 - n0, p0 + n0, Color("1c1c1c"), 4.0)
	draw_line(p0 - n0, p0 + n0, Color("f2efe6"), 2.0)

