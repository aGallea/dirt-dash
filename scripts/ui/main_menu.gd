class_name MainMenu
extends Control
## Title menu: Play 1P / Play 2P, track select, laps, controls, sound.

signal play_requested(humans: int)
signal track_changed(index: int)
signal sound_toggled
signal online_requested
signal update_requested

var track_index: int = 0
var laps: int = GameConfig.DEFAULT_LAPS
var track_names: Array[String] = []

var _track_btn: Button
var _laps_btn: Button
var _sound_btn: Button
var _desc: Label
var _thumb: TrackThumb
var _play1: Button
var _play2: Button
var _online_btn: Button
var _controls_btn: Button
var _help: Label
var _ios_hint: Label
var _panel: PanelContainer
var _version: Label
var _update_btn: Button

const KEYS_HELP := "P1: W A S D  drive  ·  L-Shift / Space  nitro  ·  E  use item  (1 player: arrows too)\nP2: Arrow keys  drive  ·  R-Shift / Enter  nitro  ·  /  or R-Ctrl  use item\nDrive through ? crates for items  ·  M: mute  ·  Esc: back to menu"
const TOUCH_HELP := "Left thumb: %s  ·  Right thumb: GAS / BRAKE / NITRO / FIRE\nDrive through ? crates for items, FIRE uses them  ·  Top-left: menu, sound"
const STEER_HELP := {"stick": "push where you want to go", "wheel": "slide left / right to steer"}
var _touch_help := false


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for path in GameConfig.TRACKS:
		var t := TrackData.load_from_file(path)
		track_names.append(t.name)

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UIStyle.panel_box())
	panel.set_anchors_preset(Control.PRESET_CENTER)
	add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	panel.add_child(box)

	box.add_child(UIStyle.label("DIRT DASH", 54, Color("ffb347")))
	box.add_child(UIStyle.label("retro off-road arcade racing", 15, Color("d8c3a0")))
	box.add_child(HSeparator.new())

	# Two columns: what to do on the left, the track being picked on the right
	# (with a little map of it, since this panel hides the track behind).
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 18)
	box.add_child(cols)
	var left := VBoxContainer.new()
	left.add_theme_constant_override("separation", 10)
	left.custom_minimum_size = Vector2(300, 0)
	cols.add_child(left)
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 8)
	cols.add_child(right)

	_play1 = _button(left, "PLAY 1P  vs 3 CPU", func() -> void: play_requested.emit(1))
	_play2 = _button(left, "PLAY 2P  vs 2 CPU", func() -> void: play_requested.emit(2))
	_online_btn = _button(left, "PLAY ONLINE", func() -> void: online_requested.emit())
	_online_btn.visible = false
	_laps_btn = _button(left, "", _cycle_laps)
	_controls_btn = _button(left, "", _cycle_controls)
	_sound_btn = _button(left, "", _toggle_sound)

	_track_btn = _button(right, "", _cycle_track)
	_thumb = TrackThumb.new()
	_thumb.custom_minimum_size = Vector2(352, 198)
	_thumb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	right.add_child(_thumb)
	_desc = UIStyle.label("", 13, Color("bfae8f"))
	_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_desc.custom_minimum_size = Vector2(352, 36)
	right.add_child(_desc)

	box.add_child(HSeparator.new())
	_help = UIStyle.label(KEYS_HELP, 13, Color("d8c3a0"))
	box.add_child(_help)
	_ios_hint = UIStyle.label("iPhone: tap Share, then Add to Home Screen, to play fullscreen", 13, Color("ffd84a"))
	_ios_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_ios_hint.visible = WebShell.is_ios() and not WebShell.is_standalone()
	box.add_child(_ios_hint)
	# A newer version is ready: offer it here rather than reload unasked.
	_update_btn = _button(box, "NEW VERSION READY  -  TAP TO UPDATE", func() -> void: update_requested.emit())
	_update_btn.add_theme_color_override("font_color", Color("ffd84a"))
	_update_btn.visible = false
	_version = UIStyle.label(BuildInfo.label(), 11, Color("8a7a60"))
	_version.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	box.add_child(_version)
	_panel = panel
	_refresh()
	# Centre after layout, and again whenever the window changes shape.
	get_viewport().size_changed.connect(_recentre)
	await get_tree().process_frame
	_recentre()
	grab()


func show_update(on: bool) -> void:
	if _update_btn.visible == on:
		return
	_update_btn.visible = on
	_panel.reset_size()
	_recentre.call_deferred()


## ONLINE appears only when the game knows where the relay is.
func set_online_available(on: bool) -> void:
	_online_btn.visible = on
	_panel.reset_size()
	_recentre.call_deferred()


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


func _cycle_controls() -> void:
	GameSettings.controls = "stick" if GameSettings.controls == "wheel" else "wheel"
	GameSettings.save_to()
	_refresh()


## Phones: bigger buttons, touch help, and no 2-player (one screen, one player).
func apply_touch_mode() -> void:
	_play2.visible = false
	for b in [_play1, _online_btn, _track_btn, _laps_btn, _controls_btn, _sound_btn, _update_btn]:
		b.custom_minimum_size.y = 56.0
		b.add_theme_font_size_override("font_size", 22)
	_touch_help = true
	_refresh()
	_panel.reset_size()
	await get_tree().process_frame
	_recentre()


func _refresh() -> void:
	_track_btn.text = "TRACK:  %s  >" % track_names[track_index]
	var t := TrackData.load_from_file(GameConfig.TRACKS[track_index])
	_desc.text = t.description
	_thumb.show_track(t)
	_laps_btn.text = "LAPS:  %d  >" % laps
	_controls_btn.text = "CONTROLS:  %s  >" % GameSettings.controls.to_upper()
	_sound_btn.text = "SOUND:  %s" % ("OFF" if GameSettings.muted else "ON")
	if _touch_help:
		_help.text = TOUCH_HELP % STEER_HELP.get(GameSettings.controls, STEER_HELP["stick"])
