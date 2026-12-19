class_name OnlineMenu
extends Control
## Online races: enter a name, create or join a room by code, then the lobby
## (players, and for the host: track, laps, computer drivers, START).

signal create_pressed(player_name: String)
signal join_pressed(player_name: String, code: String)
signal settings_changed(track: int, laps: int, fill: int)
signal start_pressed
signal leave_pressed
signal back_pressed
signal retry_pressed
signal update_pressed
signal share_pressed

const FILL_STEPS: Array[int] = [0, 4, 8]
const UNREACHABLE := "Can't reach online races — they may be full for today. Try again later."
const LATE_NOTE := "Race in progress — you're in the next one"

var _panel: PanelContainer
var _entry: VBoxContainer
var _lobby: VBoxContainer
var _notice: VBoxContainer
var _name_edit: LineEdit
var _code_edit: LineEdit
var _create_btn: Button
var _join_btn: Button
var _code_label: Label
var _share_btn: Button
var _link_label: Label
var _share_note: Label
var _players: GridContainer
var _track_btn: Button
var _laps_btn: Button
var _fill_btn: Button
var _start_btn: Button
var _settings_note: Label
var _status: Label
var _message: Label
var _retry_btn: Button
var _update_btn: Button
var _buttons: Array[Button] = []
var _keypad: KeyPad
var _track_names: Array[String] = []
var _settings := {"track": 0, "laps": 3, "fill": 0}


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for path in GameConfig.TRACKS:
		_track_names.append(TrackData.load_from_file(path).name)
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", UIStyle.panel_box())
	_panel.custom_minimum_size = Vector2(460, 0)
	add_child(_panel)
	var stack := VBoxContainer.new()
	_panel.add_child(stack)
	stack.add_child(UIStyle.label("ONLINE RACE", 34, Color("ffb347")))

	_entry = _page(stack)
	_entry.add_child(UIStyle.label("Your name", 15, Color("d8c3a0")))
	_name_edit = _edit(_entry, "Name", 12)
	_create_btn = _button(_entry, "CREATE ROOM", func() -> void:
		create_pressed.emit(GameSettings.clean_name(_name_edit.text)))
	_entry.add_child(HSeparator.new())
	_entry.add_child(UIStyle.label("Have a code from a friend?", 15, Color("d8c3a0")))
	_code_edit = _edit(_entry, "CODE", 4)
	_code_edit.text_changed.connect(_on_code_changed)
	_join_btn = _button(_entry, "JOIN ROOM", func() -> void:
		join_pressed.emit(GameSettings.clean_name(_name_edit.text), _code_edit.text))
	_button(_entry, "BACK", func() -> void: back_pressed.emit())

	_lobby = _page(stack)
	_lobby.add_child(UIStyle.label("Room code — share it with your friends", 14, Color("d8c3a0")))
	_code_label = UIStyle.label("", 52, Color("ffd84a"))
	_lobby.add_child(_code_label)
	_share_btn = _button(_lobby, "SHARE LINK", func() -> void: share_pressed.emit())
	_link_label = UIStyle.label("", 13, Color("d8c3a0"))
	_lobby.add_child(_link_label)
	_share_note = UIStyle.label("", 15, Color("ffd84a"))
	_share_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_share_note.custom_minimum_size = Vector2(420, 0)
	_lobby.add_child(_share_note)
	_players = GridContainer.new()
	_players.add_theme_constant_override("v_separation", 2)
	_players.add_theme_constant_override("h_separation", 24)
	_players.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_lobby.add_child(_players)
	_lobby.add_child(HSeparator.new())
	_settings_note = UIStyle.label("", 15, Color("d8c3a0"))
	_lobby.add_child(_settings_note)
	_track_btn = _button(_lobby, "", func() -> void: _change("track", (int(_settings["track"]) + 1) % _track_names.size()))
	_laps_btn = _button(_lobby, "", func() -> void:
		var i := GameConfig.LAP_OPTIONS.find(int(_settings["laps"]))
		_change("laps", GameConfig.LAP_OPTIONS[(i + 1) % GameConfig.LAP_OPTIONS.size()]))
	_fill_btn = _button(_lobby, "", func() -> void:
		var i := FILL_STEPS.find(int(_settings["fill"]))
		_change("fill", FILL_STEPS[(i + 1) % FILL_STEPS.size()]))
	_status = UIStyle.label("", 15, Color("ffd84a"))
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_lobby.add_child(_status)
	_start_btn = _button(_lobby, "START RACE", func() -> void: start_pressed.emit())
	_button(_lobby, "LEAVE ROOM", func() -> void: leave_pressed.emit())

	_notice = _page(stack)
	_message = UIStyle.label("", 20, Color("f4e4c8"))
	_message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_message.custom_minimum_size = Vector2(420, 0)
	_notice.add_child(_message)
	_update_btn = _button(_notice, "UPDATE NOW", func() -> void: update_pressed.emit())
	_keypad = KeyPad.new()
	add_child(_keypad)
	_name_edit.gui_input.connect(_on_edit_input.bind(_name_edit, "Your name", ""))
	_code_edit.gui_input.connect(_on_edit_input.bind(_code_edit, "Room code", NetSession.CODE_LETTERS))
	_retry_btn = _button(_notice, "TRY AGAIN", func() -> void: retry_pressed.emit())
	_button(_notice, "BACK", func() -> void: back_pressed.emit())

	if TouchControls.touch_mode:
		apply_touch_mode()
	get_viewport().size_changed.connect(_recentre)
	show_entry()


func _page(parent: Control) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 8)
	parent.add_child(v)
	return v


func _edit(parent: Control, placeholder: String, max_len: int) -> LineEdit:
	var e := LineEdit.new()
	e.placeholder_text = placeholder
	e.max_length = max_len
	e.alignment = HORIZONTAL_ALIGNMENT_CENTER
	e.custom_minimum_size = Vector2(0, 44)
	e.add_theme_font_size_override("font_size", 22)
	parent.add_child(e)
	return e


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	UIStyle.style_button(b)
	b.pressed.connect(cb)
	parent.add_child(b)
	_buttons.append(b)
	return b


func _show_page(page: Control) -> void:
	for p in [_entry, _lobby, _notice]:
		p.visible = p == page
	_panel.reset_size()
	_recentre.call_deferred()


func _recentre() -> void:
	_panel.position = UIStyle.center_in(UIStyle.visible_rect(self), _panel.size)


## Phones: a tap on a field opens the in-game keypad.
func _on_edit_input(event: InputEvent, field: LineEdit, title: String, allowed: String) -> void:
	if not TouchControls.touch_mode or _keypad.visible:
		return
	# On lift: opening on touch-down would let the same tap hit a key.
	var tap: bool = (event is InputEventMouseButton and not event.pressed and event.button_index == MOUSE_BUTTON_LEFT) \
		or (event is InputEventScreenTouch and not event.pressed)
	if tap:
		_keypad.open(field, title, allowed)


## Room codes use only the letters the relay accepts.
func _on_code_changed(text: String) -> void:
	var clean := ""
	for ch in text.to_upper():
		if ch in NetSession.CODE_LETTERS:
			clean += ch
	if clean != text:
		_code_edit.text = clean
		_code_edit.caret_column = clean.length()


func show_entry(code: String = "") -> void:
	_name_edit.text = GameSettings.player_name
	_code_edit.text = code
	_show_page(_entry)
	var first: Control = _create_btn if code == "" else _join_btn
	(_name_edit if _name_edit.text == "" else first).grab_focus.call_deferred()


## After SHARE LINK: what happened ("" hides the note).
func show_share_note(text: String) -> void:
	_share_note.text = text
	_share_note.visible = text != ""
	_panel.reset_size()
	_recentre.call_deferred()


func show_lobby(code: String, players: Array, host_pid: String, my_pid: String, settings: Dictionary, phase: String) -> void:
	_settings = settings.duplicate()
	if _code_label.text != code:
		_share_note.text = ""
	_code_label.text = code
	_link_label.text = RoomLink.make(RoomLink.page(), code).trim_prefix("https://")
	_share_note.visible = _share_note.text != ""
	for c in _players.get_children():
		_players.remove_child(c)
		c.queue_free()
	# Two columns for big rooms, so 10 names still fit on a phone.
	_players.columns = 1 if players.size() <= 5 else 2
	for p: Dictionary in players:
		var txt: String = p["name"]
		if p["pid"] == host_pid:
			txt += "  (host)"
		if p["pid"] == my_pid:
			txt += "  — you"
		if not p["connected"]:
			txt += "  … reconnecting"
		_players.add_child(UIStyle.label(txt, 18, Color.WHITE if p["connected"] else Color("8f8270")))
	var host := host_pid == my_pid
	var track := clampi(int(_settings.get("track", 0)), 0, _track_names.size() - 1)
	_track_btn.text = "TRACK:  %s  >" % _track_names[track]
	_laps_btn.text = "LAPS:  %d  >" % int(_settings.get("laps", 3))
	var fill := int(_settings.get("fill", 0))
	_fill_btn.text = "COMPUTER DRIVERS:  %s  >" % ("OFF" if fill == 0 else "FILL TO %d" % fill)
	for b in [_track_btn, _laps_btn, _fill_btn, _start_btn]:
		b.visible = host and phase == "lobby"
	_settings_note.visible = not host
	_settings_note.text = "%s · %d laps · computer drivers %s" % [
		_track_names[track], int(_settings.get("laps", 3)), "off" if fill == 0 else "fill to %d" % fill]
	if phase == "racing":
		_status.text = LATE_NOTE
	elif host:
		_status.text = ""
	else:
		_status.text = "Waiting for the host to start"
	_status.visible = _status.text != ""
	_show_page(_lobby)


func show_message(text: String, can_retry: bool) -> void:
	_message.text = text
	_retry_btn.visible = can_retry
	_update_btn.visible = false
	_show_page(_notice)


func show_update_needed() -> void:
	show_message("Update needed", false)
	_update_btn.visible = true


func _change(key: String, value: int) -> void:
	_settings[key] = value
	settings_changed.emit(int(_settings["track"]), int(_settings["laps"]), int(_settings["fill"]))


## Phones: bigger buttons.
func apply_touch_mode() -> void:
	for e in [_name_edit, _code_edit]:
		e.virtual_keyboard_enabled = false
	for b in _buttons:
		b.custom_minimum_size.y = 56.0
		b.add_theme_font_size_override("font_size", 22)
	_panel.reset_size()
	_recentre.call_deferred()
