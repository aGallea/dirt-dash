class_name SkidLayer
extends Node2D
## Persistent skid marks / dirt ruts.
##
## Marks are painted into an off-screen SubViewport that is never cleared
## (CLEAR_MODE_NEVER after the first frame), so every mark stays for the whole
## race at zero ongoing cost. The viewport texture is shown with a Sprite2D.
## Each frame only the *new* segments are drawn into it.

var _viewport: SubViewport
var _painter: Node2D
var _sprite: Sprite2D
var _pending: Array = []   # [a: Vector2, b: Vector2, color: Color, width: float]


func setup(size: Vector2i) -> void:
	_viewport = SubViewport.new()
	_viewport.size = size
	_viewport.transparent_bg = true
	_viewport.disable_3d = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_viewport.render_target_clear_mode = SubViewport.CLEAR_MODE_ONCE  # becomes NEVER after one clear
	add_child(_viewport)
	_painter = Node2D.new()
	_painter.draw.connect(_on_painter_draw)
	_viewport.add_child(_painter)
	_sprite = Sprite2D.new()
	_sprite.centered = false
	_sprite.texture = _viewport.get_texture()
	add_child(_sprite)


func add_mark(a: Vector2, b: Vector2, color: Color, width: float) -> void:
	_pending.append([a, b, color, width])


func _process(_delta: float) -> void:
	# Always redraw: an un-refreshed canvas item would repaint its old
	# commands every frame and keep darkening the marks.
	if _painter:
		_painter.queue_redraw()


func _on_painter_draw() -> void:
	for m in _pending:
		_painter.draw_line(m[0], m[1], m[2], m[3], true)
	_pending.clear()
