class_name MainMenu
extends Control
## Title menu: Play 1P / Play 2P, track select, laps, sound.

signal play_requested(humans: int)
signal track_changed(index: int)
signal sound_toggled

var track_index: int = 0
var laps: int = GameConfig.DEFAULT_LAPS
var track_names: Array[String] = []

var _track_btn: Button
var _laps_btn: Button
var _sound_btn: Button
var _desc: Label
var _play1: Button
var _panel: PanelContainer


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for path in GameConfig.TRACKS:
		var t := TrackData.load_from_file(path)
		track_names.append(t.name)

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UIStyle.panel_box())
	panel.custom_minimum_size = Vector2(440, 0)
	panel.set_anchors_preset(Control.PRESET_CENTER)
	add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)

	box.add_child(UIStyle.label("DIRT DASH", 54, Color("ffb347")))
	box.add_child(UIStyle.label("retro off-road arcade racing", 15, Color("d8c3a0")))
	box.add_child(HSeparator.new())

	_play1 = _button(box, "PLAY 1P  vs 3 CPU", func() -> void: play_requested.emit(1))
	_button(box, "PLAY 2P  vs 2 CPU", func() -> void: play_requested.emit(2))
	_track_btn = _button(box, "", _cycle_track)
	_desc = UIStyle.label("", 13, Color("bfae8f"))
	_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_desc.custom_minimum_size = Vector2(400, 36)
	box.add_child(_desc)
	_laps_btn = _button(box, "", _cycle_laps)
	_sound_btn = _button(box, "", _toggle_sound)

	box.add_child(HSeparator.new())
	var help := UIStyle.label(
		"P1: W A S D  drive  ·  L-Shift / Space  nitro\nP2: Arrow keys  drive  ·  R-Shift / Enter  nitro\nM: mute  ·  Esc: back to menu", 13, Color("d8c3a0"))
	box.add_child(help)
	_refresh()
	# Centre after layout, and again whenever the window changes shape.
	_panel = panel
	get_viewport().size_changed.connect(_recentre)
	await get_tree().process_frame
	_recentre()
	grab()


func _recentre() -> void:
	_panel.position = UIStyle.center_in(UIStyle.visible_rect(self), _panel.size)


func grab() -> void:
	if _play1 and is_visible_in_tree():
		_play1.grab_focus()


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	UIStyle.style_button(b)
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _cycle_track() -> void:
	track_index = (track_index + 1) % GameConfig.TRACKS.size()
	_refresh()
	track_changed.emit(track_index)


func _cycle_laps() -> void:
	var i := GameConfig.LAP_OPTIONS.find(laps)
	laps = GameConfig.LAP_OPTIONS[(i + 1) % GameConfig.LAP_OPTIONS.size()]
	_refresh()


func _toggle_sound() -> void:
	sound_toggled.emit()


func _refresh() -> void:
	_track_btn.text = "TRACK:  %s  ▸" % track_names[track_index]
	var t := TrackData.load_from_file(GameConfig.TRACKS[track_index])
	_desc.text = t.description
	_laps_btn.text = "LAPS:  %d  ▸" % laps
	_sound_btn.text = "SOUND:  %s" % ("OFF" if Sfx.muted else "ON")
