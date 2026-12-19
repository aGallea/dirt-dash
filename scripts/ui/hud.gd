class_name RaceHUD
extends Control
## In-race HUD: one badge per car (colour, driver, position, lap, nitro pips),
## the race clock, countdown lights and a small key hint line.

var race: Race

var _font: Font


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font


func bind(r: Race) -> void:
	race = r


func _process(_delta: float) -> void:
	queue_redraw()


var _origin := Vector2.ZERO


## Extra height taken by a second row of badges (online races with > 4 cars).
func _badge_rows_extra() -> float:
	return 38.0 if race.cars.size() > 5 else 0.0


func _draw() -> void:
	if race == null or not is_instance_valid(race):
		return
	# The HUD is laid out for 1280x720: keep it over the centred game area.
	_origin = UIStyle.center_in(UIStyle.visible_rect(self), UIStyle.BASE_SIZE)
	draw_set_transform(_origin)
	_draw_badges()
	draw_set_transform(_origin)
	_draw_item_slots()
	draw_set_transform(_origin + Vector2(0, _badge_rows_extra()))
	_draw_banners()
	_draw_clock()
	_draw_countdown()
	draw_set_transform(_origin)
	if not TouchControls.touch_mode:
		_draw_string_outlined("M: mute   Esc: menu", Vector2(10, 712), 12, Color(1, 1, 1, 0.55), HORIZONTAL_ALIGNMENT_LEFT)


func _draw_badges() -> void:
	var w := 196.0
	var h := 34.0
	var gap := 8.0
	# Up to 4 cars on one row; online races with more use rows of 5.
	var per_row := 4 if race.cars.size() <= 4 else 5
	var total := w * per_row + gap * (per_row - 1)
	var x0 := (1280.0 - total) * 0.5
	for car in race.cars:
		if car.gone:
			continue
		var x := x0 + (car.car_index % per_row) * (w + gap)
		var y := 4.0 + (car.car_index / per_row) * (h + 4.0)
		draw_set_transform(_origin + Vector2(0, y - 4.0))
		var r := Rect2(x, 4.0, w, h)
		draw_rect(r, Color(0.06, 0.05, 0.04, 0.72))
		draw_rect(Rect2(x, 4.0, 6.0, h), car.body_color)
		if car.is_you if race.online else car.is_human:
			draw_rect(r, Color(1, 1, 1, 0.8), false, 1.5)
		# Position
		var place_col := Color("ffd84a") if car.place == 1 else Color.WHITE
		_draw_string_outlined(GameConfig.ordinal(car.place), Vector2(x + 12.0, 31.0), 22, place_col, HORIZONTAL_ALIGNMENT_LEFT)
		# Driver tag + lap
		var tag: String = car.display_name.left(9) if race.online else (("P%d" % car.player_num) if car.is_human else "CPU")
		_draw_string_outlined(tag, Vector2(x + 62.0, 19.0), 12, car.body_color.lightened(0.3), HORIZONTAL_ALIGNMENT_LEFT)
		var lap_txt := "FIN" if car.finished else "Lap %d/%d" % [clampi(car.laps_completed + 1, 1, race.total_laps), race.total_laps]
		_draw_string_outlined(lap_txt, Vector2(x + 62.0, 34.0), 13, Color.WHITE, HORIZONTAL_ALIGNMENT_LEFT)
		# Nitro pips
		for p in car.nitro_max_pips:
			var c := Vector2(x + 150.0 + p * 13.0, 21.0)
			var lit := p < car.nitro_pips
			draw_circle(c, 5.0, Color(0, 0, 0, 0.6))
			draw_circle(c, 4.0, Color("ff8a1f") if lit else Color(0.3, 0.3, 0.3))
			if lit and car.is_boosting():
				draw_circle(c, 2.0, Color("fff1a0"))
		if car.is_boosting():
			draw_rect(Rect2(x + 144.0, 30.0, 44.0 * car.nitro_time / car.nitro_duration, 3.0), Color("ffb347"))


## The held item of each player on this device, in a box under their badge.
func _draw_item_slots() -> void:
	if race.attract_mode:
		return
	var w := 196.0
	var h := 34.0
	var gap := 8.0
	var per_row := 4 if race.cars.size() <= 4 else 5
	var x0 := (1280.0 - (w * per_row + gap * (per_row - 1))) * 0.5
	var rows := 1 + (race.cars.size() - 1) / per_row
	for car in race.cars:
		if car.gone or not (car.is_you if race.online else car.is_human):
			continue
		var x := x0 + (car.car_index % per_row) * (w + gap) + w - 44.0
		var y := 4.0 + rows * (h + 4.0) + 2.0
		var box := Rect2(x, y, 44.0, 44.0)
		var col := ItemIcons.accent(car.item)
		draw_rect(box, Color(0.06, 0.05, 0.04, 0.72))
		draw_rect(box, col if car.item != ItemIcons.Kind.NONE else Color(1, 1, 1, 0.25), false, 2.0)
		if car.item != ItemIcons.Kind.NONE:
			ItemIcons.draw(self, car.item, box.get_center(), 34.0)
			if not TouchControls.touch_mode:
				var key := "/" if not race.online and race.human_count > 1 and car.player_num == 2 else "E"
				_draw_string_outlined(key, Vector2(x + 38.0, y + 41.0), 12, Color(1, 1, 1, 0.85), HORIZONTAL_ALIGNMENT_CENTER)


## Short item messages ("ROCKET HIT!", "BLOCKED!") for the players here.
func _draw_banners() -> void:
	if race.items == null:
		return
	var y := 128.0
	for b in race.items.banners:
		var left := float(b["until"]) - race.race_time
		var col: Color = b["color"]
		col.a = clampf(left / 0.4, 0.0, 1.0)
		var size := 30 if left < 1.45 else 34   # small pop when it appears
		_draw_string_outlined(b["text"], Vector2(640, y), size, col, HORIZONTAL_ALIGNMENT_CENTER)
		y += 36.0


func _draw_clock() -> void:
	if race.attract_mode:
		return
	var t := race.race_time if race.state != Race.State.COUNTDOWN else 0.0
	_draw_string_outlined(GameConfig.format_time(t), Vector2(640, 62), 18, Color.WHITE, HORIZONTAL_ALIGNMENT_CENTER)


func _draw_countdown() -> void:
	if race.attract_mode:
		return
	var t := race.countdown_t
	var go_window := race.state == Race.State.RACING and race.race_time < 1.0
	if race.state != Race.State.COUNTDOWN and not go_window:
		return
	var center := Vector2(640, 300)
	var panel := Rect2(center - Vector2(110, 40), Vector2(220, 80))
	draw_rect(panel, Color(0.05, 0.05, 0.05, 0.85))
	draw_rect(panel, Color(0.6, 0.6, 0.6), false, 2.0)
	for i in 3:
		var c := center + Vector2((i - 1) * 64.0, 0)
		var lit_red := race.state == Race.State.COUNTDOWN and t >= float(i)
		var col := Color(0.25, 0.08, 0.08)
		if go_window:
			col = Color("3dff6a")
		elif lit_red:
			col = Color("ff3030")
		draw_circle(c, 25.0, Color(0, 0, 0))
		draw_circle(c, 22.0, col)
		draw_circle(c + Vector2(-7, -7), 6.0, Color(1, 1, 1, 0.25))
	if go_window:
		_draw_string_outlined("GO!", center + Vector2(0, 92), 48, Color("3dff6a"), HORIZONTAL_ALIGNMENT_CENTER)


func _draw_string_outlined(text: String, pos: Vector2, size: int, col: Color, align: HorizontalAlignment) -> void:
	var width := -1.0
	var p := pos
	if align == HORIZONTAL_ALIGNMENT_CENTER:
		var sz := _font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size)
		p.x -= sz.x * 0.5
	draw_string_outline(_font, p, text, HORIZONTAL_ALIGNMENT_LEFT, width, size, 4, Color(0, 0, 0, 0.85))
	draw_string(_font, p, text, HORIZONTAL_ALIGNMENT_LEFT, width, size, col)
