extends SceneTree
## Dev tool: draws the home-screen icons (red car on a dirt track).
## Run: godot --headless --path . -s res://scripts/dev/make_icons.gd

const GRASS := Color(0.16, 0.17, 0.1)
const DIRT := Color("8a4b2a")
const VERGE := Color("c9a46a")
const RED := Color("e23b3b")


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://icons"))
	for size in [144, 180, 512]:
		var img := _draw_icon(size)
		var path := "res://icons/icon_%d.png" % size
		img.save_png(ProjectSettings.globalize_path(path))
		print("wrote ", path)
	quit()


func _draw_icon(n: int) -> Image:
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	img.fill(GRASS)
	var s := n / 64.0   # design grid: 64 x 64
	# Track band across the middle with light verges.
	_rect(img, s, 0, 18, 64, 28, VERGE)
	_rect(img, s, 0, 21, 64, 22, DIRT)
	# Start line checks.
	for i in 6:
		_rect(img, s, 44 + (i % 2) * 3, 21 + i * 3.7, 3, 3.7, Color.WHITE)
	# Red car pointing right: wheels, body, cabin, windshield.
	for wx in [17, 33]:
		_rect(img, s, wx, 22, 7, 4, Color(0.08, 0.08, 0.08))
		_rect(img, s, wx, 38, 7, 4, Color(0.08, 0.08, 0.08))
	_rect(img, s, 12, 25, 32, 14, RED)
	_rect(img, s, 20, 27, 12, 10, RED.darkened(0.25))
	_rect(img, s, 32, 27, 5, 10, Color("9fd3ff"))
	_rect(img, s, 41, 26, 3, 3, Color("ffe38a"))
	_rect(img, s, 41, 35, 3, 3, Color("ffe38a"))
	return img


func _rect(img: Image, s: float, x: float, y: float, w: float, h: float, col: Color) -> void:
	img.fill_rect(Rect2i(roundi(x * s), roundi(y * s), roundi(w * s), roundi(h * s)), col)
