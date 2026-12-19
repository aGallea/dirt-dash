class_name KeyPad
extends Control
## On-screen keyboard for phones. A web game can't open the phone's own
## keyboard reliably (and never while fullscreen), so names and room codes
## are typed here. open() a LineEdit; keys edit it directly and fire its
## text_changed, so the field's own filters still apply.

signal closed

const ROWS: Array[String] = ["1234567890", "QWERTYUIOP", "ASDFGHJKL", "ZXCVBNM"]
const KEY_SIZE := Vector2(96, 64)

var target: LineEdit
var _allowed := ""
var _shift := false
var _keys := {}   # key name -> Button
var _title: Label
var _preview: Label
var _box: PanelContainer


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.75)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(dim)
	_box = PanelContainer.new()
	_box.add_theme_stylebox_override("panel", UIStyle.panel_box(Color(0.09, 0.07, 0.05, 1.0)))
	add_child(_box)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_box.add_child(box)
	_title = UIStyle.label("", 18, Color("d8c3a0"))
	box.add_child(_title)
	_preview = UIStyle.label("", 40, Color("ffd84a"))
	box.add_child(_preview)
	for row in ROWS:
		var line := _row(box)
		for ch in row:
			_key(line, ch, ch, KEY_SIZE.x)
	var bottom := _row(box)
	_key(bottom, "SHIFT", "SHIFT", KEY_SIZE.x * 1.6)
	_key(bottom, "SPACE", "SPACE", KEY_SIZE.x * 3.4)
	_key(bottom, "BACK", "DEL", KEY_SIZE.x * 1.6)
	_key(bottom, "DONE", "OK", KEY_SIZE.x * 2.0, Color("4caf50"))


func _row(parent: Control) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.alignment = BoxContainer.ALIGNMENT_CENTER
	h.add_theme_constant_override("separation", 6)
	parent.add_child(h)
	return h


func _key(parent: Control, key: String, text: String, width: float, accent := Color("d9772f")) -> void:
	var b := Button.new()
	b.text = text
	UIStyle.style_button(b, accent)
	b.custom_minimum_size = Vector2(width, KEY_SIZE.y)
	b.add_theme_font_size_override("font_size", 26)
	b.focus_mode = Control.FOCUS_NONE
	b.pressed.connect(press.bind(key))
	parent.add_child(b)
	_keys[key] = b


## Edit `field`. `allowed` limits the letters (room codes); empty = names:
## letters, digits and space, a capital first.
func open(field: LineEdit, title: String, allowed: String = "") -> void:
	target = field
	_allowed = allowed
	_title.text = title
	_shift = field.text == ""
	for k: String in _keys:
		var b: Button = _keys[k]
		b.disabled = not key_enabled(k)
		b.visible = not (allowed != "" and k in ["SHIFT", "SPACE"])
	_refresh()
	visible = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	_fit()


## Cover the whole visible screen (wider phones see past the 1280x720 game).
func _fit() -> void:
	var view := UIStyle.visible_rect(self)
	set_anchors_preset(Control.PRESET_TOP_LEFT)
	global_position = view.position
	size = view.size
	_box.reset_size()
	_box.position = (view.size - _box.size) * 0.5


func close() -> void:
	visible = false
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	if target:
		target.release_focus()
	target = null
	closed.emit()


func key_enabled(key: String) -> bool:
	if key.length() > 1 or _allowed == "":
		return true
	return key in _allowed


func press(key: String) -> void:
	if target == null:
		return
	match key:
		"DONE":
			close()
			return
		"SHIFT":
			_shift = not _shift
		"BACK":
			_set_text(target.text.left(-1))
		"SPACE":
			if _allowed == "":
				_type(" ")
		_:
			if key_enabled(key):
				_type(key if _shift or _allowed != "" else key.to_lower())
				_shift = false
	_refresh()


func preview_text() -> String:
	return _preview.text


func _type(ch: String) -> void:
	if target.max_length > 0 and target.text.length() >= target.max_length:
		return
	_set_text(target.text + ch)


func _set_text(t: String) -> void:
	target.text = t
	target.caret_column = t.length()
	target.text_changed.emit(t)


func _refresh() -> void:
	if target == null:
		return
	_preview.text = target.text + "_"
	for row in ROWS:
		for ch in row:
			var b: Button = _keys[ch]
			b.text = ch if _shift or _allowed != "" else ch.to_lower()
