class_name FinishScreen
extends Control
## Results: final standings, each car's total time and best lap, plus the
## winning race time and the fastest lap overall. Rematch / Menu buttons.

signal rematch_requested
signal menu_requested

var _panel: PanelContainer
var _rows: VBoxContainer
var _summary: Label
var _rematch: Button
var _menu_btn: Button


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel = PanelContainer.new()
	_panel.add_theme_stylebox_override("panel", UIStyle.panel_box())
	_panel.custom_minimum_size = Vector2(560, 0)
	add_child(_panel)
	get_viewport().size_changed.connect(_recentre)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	_panel.add_child(box)
	box.add_child(UIStyle.label("RACE RESULTS", 40, Color("ffb347")))
	box.add_child(HSeparator.new())
	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 6)
	box.add_child(_rows)
	box.add_child(HSeparator.new())
	_summary = UIStyle.label("", 15, Color("d8c3a0"))
	box.add_child(_summary)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 16)
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(buttons)
	_rematch = Button.new()
	_rematch.text = "REMATCH"
	UIStyle.style_button(_rematch)
	_rematch.custom_minimum_size = Vector2(180, 44)
	_rematch.pressed.connect(func() -> void: rematch_requested.emit())
	buttons.add_child(_rematch)
	_menu_btn = Button.new()
	_menu_btn.text = "MENU"
	UIStyle.style_button(_menu_btn)
	_menu_btn.custom_minimum_size = Vector2(180, 44)
	_menu_btn.pressed.connect(func() -> void: menu_requested.emit())
	buttons.add_child(_menu_btn)


## Phones: taller buttons for thumbs.
## Online, "rematch" means going back to the room's lobby.
func set_online(on: bool) -> void:
	_rematch.text = "BACK TO LOBBY" if on else "REMATCH"
	_rematch.custom_minimum_size.x = 220.0 if on else 180.0


func apply_touch_mode() -> void:
	for b in [_rematch, _menu_btn]:
		b.custom_minimum_size = Vector2(200, 60)
		b.add_theme_font_size_override("font_size", 22)


func show_results(results: Array, track_name: String, laps: int) -> void:
	for c in _rows.get_children():
		c.queue_free()
	var header := _row("POS", "DRIVER", "TIME", "BEST LAP", Color("bfae8f"), Color.TRANSPARENT)
	_rows.add_child(header)
	var winner_time := -1.0
	var best := INF
	var best_name := ""
	_font_size = 18 if results.size() <= 6 else 14
	for r in results:
		var who: String = r["name"] + _who_suffix(r)
		var time_txt := GameConfig.format_time(r["time"]) if r["finished"] else "DNF  %d/%d laps" % [r["laps"], laps]
		var bl: float = r["best_lap"]
		_rows.add_child(_row(GameConfig.ordinal(r["place"]), who, time_txt, GameConfig.format_time(bl), Color.WHITE if not r["human"] else Color("ffd84a"), r["color"]))
		if r["finished"] and (winner_time < 0.0 or float(r["time"]) < winner_time):
			winner_time = r["time"]
		if bl < best:
			best = bl
			best_name = r["name"]
	_summary.text = "%s · %d lap%s\nWinning race time: %s    Fastest lap: %s (%s)" % [
		track_name, laps, "" if laps == 1 else "s", GameConfig.format_time(winner_time), GameConfig.format_time(best), best_name]
	visible = true
	await get_tree().process_frame
	_recentre()
	_rematch.grab_focus()


var _font_size := 18


## Offline: "(P1)" / "(CPU)". Online the name is the player's: mark only you
## and the computer cars.
func _who_suffix(r: Dictionary) -> String:
	if r.get("you", false):
		return "  (YOU)"
	if not r["human"]:
		return "  (CPU)"
	return "" if r.has("car") and r.get("online", false) else "  (P%d)" % r["player"]


func _recentre() -> void:
	_panel.position = UIStyle.center_in(UIStyle.visible_rect(self), _panel.size)


func _row(a: String, b: String, c: String, d: String, col: Color, swatch: Color) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 12)
	var sw := ColorRect.new()
	sw.color = swatch
	sw.custom_minimum_size = Vector2(16, 16)
	sw.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(sw)
	for pair in [[a, 56], [b, 190], [c, 130], [d, 110]]:
		var l := UIStyle.label(pair[0], _font_size, col, HORIZONTAL_ALIGNMENT_LEFT)
		l.custom_minimum_size = Vector2(pair[1], 0)
		h.add_child(l)
	return h
