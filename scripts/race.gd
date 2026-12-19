class_name Race
extends Node2D
## Race manager: builds the track + cars, runs the simulation order each
## physics tick (drivers -> car physics -> walls -> car contacts -> laps),
## handles the 3-2-1-GO start, standings, hitstop and camera shake.

signal race_finished(results: Array)
signal bump_out(bytes: PackedByteArray)   ## Online: a bump for a car owned by another device.
signal states_out(bytes: PackedByteArray)  ## Online: states of the cars this device simulates.
signal finish_out(car: int, time: float)   ## Online: a car this device simulates finished.
signal end_out                             ## Online, host only: time to end the race.
signal item_out(bytes: PackedByteArray)    ## Online: an item event (pickup, oil, rocket, hit).

enum State { COUNTDOWN, RACING, FINISHED }

const CarScene := preload("res://scenes/Car.tscn")
const COUNTDOWN_LEAD := 0.8   ## Seconds before the first red light.

@export var total_laps: int = GameConfig.DEFAULT_LAPS
@export var hard_hit_speed: float = 140.0   ## Relative speed that triggers hitstop + shake.

var track: TrackData
var cars: Array[Car] = []
var state: State = State.COUNTDOWN
var countdown_t: float = -COUNTDOWN_LEAD
var race_time: float = 0.0
var attract_mode: bool = false     ## Menu background demo: all AI, no sounds, loops.
var human_count: int = 0
var finish_order: Array[Car] = []
var online: bool = false
var my_car: Car = null             ## Online: the car this device's player drives.
var remote_buffers: Dictionary = {}  ## Online: car_index -> SnapshotBuffer for remote cars.
var net_rtt_ms: int = 0              ## Online: round trip to the relay, for guessing "now".
var _bumps := BumpBook.new()
var _seed: int = 0                     ## Online: race seed, for computer drivers on handover.
var online_host: bool = false        ## Online: this device runs the computer cars and ends the race.
var bumps_taken: int = 0             ## Online: car-contact pushes applied to this device's cars.
var _start_at_ms: int = 0            ## Online: server time of GO.
var _clock: Callable                 ## Online: returns the server time in ms.
var _send_tick: int = 0
var _player_done: Dictionary = {}    ## Online: car_index -> race time a player's car finished.
var _end_sent: bool = false

var items: ItemWorld                 ## Crates, oil slicks and rockets.
var _renderer: TrackRenderer
var _overlay: TrackRenderer        ## Bridge decks + tunnel roofs, drawn above ground-level cars.
var _skids: SkidLayer
var _skids_high: SkidLayer         ## Marks laid on bridge decks.
var _markers: Node2D               ## Shows cars hidden in tunnels / under bridges.
var _car_layer: Node2D
var _fx_layer: Node2D
var _camera: Camera2D
var _shake: float = 0.0
var _hitstop_active: bool = false
var _end_timer: float = -1.0
var _last_beep: int = -1


func setup(track_path: String, humans: int, laps: int, attract: bool = false, touch: TouchControls = null) -> void:
	_build_scene(track_path, laps, attract)
	human_count = humans
	# Grid order: humans start at the back like an arcade "catch the pack".
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	for i in 4:
		var human := i < humans
		var car := _spawn_car(i, human, i + 1 if human else 0, 3 - i if humans > 0 else i)
		if human:
			car.driver = PlayerInput.new(i + 1, touch if i == 0 else null, humans == 1)
		else:
			car.driver = AIDriver.new(rng.randf_range(0.86, 0.98) if not attract else rng.randf_range(0.9, 0.98), rng.randi())
	_update_standings()


## Online race from the server's grid ([{car, pid|null, name}], in grid order).
## This device simulates its player's car and, on the host, the computer cars;
## every other car is moved by network states.
func setup_online(track_path: String, laps: int, grid: Array, my_pid: String, is_host: bool,
		seed_value: int, touch: TouchControls) -> void:
	online = true
	online_host = is_host
	_seed = seed_value
	_build_scene(track_path, laps, false)
	human_count = 0
	for entry in grid:
		var i: int = entry["car"]
		var pid: String = entry["pid"] if entry["pid"] != null else ""
		var mine := pid != "" and pid == my_pid
		var car := _spawn_car(i, pid != "", 1 if mine else 0, i)
		car.owner_pid = pid
		car.display_name = entry["name"]
		car.is_you = mine
		if pid != "":
			human_count += 1
		if mine:
			car.driver = PlayerInput.new(1, touch, true)
			my_car = car
		elif pid == "" and is_host:
			car.driver = make_online_ai(seed_value, i)
		else:
			car.local = false
			remote_buffers[i] = SnapshotBuffer.new()
	_update_standings()


## Online: run the countdown and race clock from the relay's clock, so every
## device says GO at the same moment and stamps states on the same timeline.
func start_online(start_at_ms: int, clock: Callable) -> void:
	_start_at_ms = start_at_ms
	_clock = clock


## Online: the host changed. If it's us, take over every computer car from
## its latest received state, so it carries on from where others last saw it.
func set_owner_ai(is_host: bool) -> void:
	online_host = is_host
	if not is_host:
		# Someone else drives the computer cars now: show theirs.
		for car in cars:
			if car.owner_pid == "" and car.local and not car.gone:
				car.local = false
				car.driver = null
				remote_buffers[car.car_index] = SnapshotBuffer.new()
		return
	for car in cars:
		if car.owner_pid != "" or car.local or car.gone:
			continue
		var buf: SnapshotBuffer = remote_buffers.get(car.car_index)
		if buf:
			var s := buf.extrapolated(race_ms())
			if not s.is_empty():
				car.global_position = s["pos"]
				car.rotation = s["angle"]
				car.velocity = s["vel"]
				car.z = s["z"]
				car.vz = s["vz"]
			remote_buffers.erase(car.car_index)
		car.local = true
		car.net_stale = false
		car.modulate.a = 1.0
		if car.finished:
			var ai := AIDriver.new(0.8)
			ai.cruise = true
			car.driver = ai
		else:
			car.driver = make_online_ai(_seed, car.car_index)


## The computer driver for online car i: the same on whichever device runs it.
static func make_online_ai(seed_value: int, i: int) -> AIDriver:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + i
	return AIDriver.new(rng.randf_range(0.86, 0.98), seed_value + i)


func _build_scene(track_path: String, laps: int, attract: bool) -> void:
	track = TrackData.load_from_file(track_path)
	total_laps = laps
	attract_mode = attract

	# Draw order (z_index): ground track -10, ground marks -5, ground cars 0,
	# FX 1, bridge decks / tunnel roofs 5, deck marks 6, deck cars 10, markers 20.
	_renderer = TrackRenderer.new()
	_renderer.name = "TrackRenderer"
	_renderer.z_index = -10
	add_child(_renderer)
	_renderer.setup(track, TrackRenderer.Layer.GROUND)

	_skids = SkidLayer.new()
	_skids.name = "SkidLayer"
	_skids.z_index = -5
	add_child(_skids)
	_skids.setup(Vector2i(1280, 720))

	items = ItemWorld.new()
	add_child(items)
	items.setup(self)

	_car_layer = Node2D.new()
	_car_layer.name = "Cars"
	add_child(_car_layer)
	_fx_layer = Node2D.new()
	_fx_layer.name = "FX"
	_fx_layer.z_index = 1
	add_child(_fx_layer)

	_overlay = TrackRenderer.new()
	_overlay.name = "TrackOverlay"
	_overlay.z_index = 5
	add_child(_overlay)
	_overlay.setup(track, TrackRenderer.Layer.OVERLAY)

	_skids_high = SkidLayer.new()
	_skids_high.name = "DeckSkidLayer"
	_skids_high.z_index = 6
	add_child(_skids_high)
	_skids_high.setup(Vector2i(1280, 720))

	_markers = Node2D.new()
	_markers.name = "HiddenCarMarkers"
	_markers.z_index = 20
	_markers.draw.connect(_draw_markers)
	add_child(_markers)

	_camera = Camera2D.new()
	_camera.position = Vector2(640, 360)
	add_child(_camera)
	_camera.make_current()


func _spawn_car(i: int, human: bool, pnum: int, grid_pos: int) -> Car:
	var car: Car = CarScene.instantiate()
	_car_layer.add_child(car)
	car.setup(i, human, pnum)
	car.apply_track_physics(track.physics)
	var slot := track.grid_slot(grid_pos)
	car.position = slot["pos"]
	car.rotation = slot["heading"]
	# Drawn smoothed between physics steps: start in place, no slide from (0, 0).
	car.reset_physics_interpolation()
	var proj := track.project(car.position)
	car.track_s = proj["s"]
	car.track_index = proj["index"]
	car.boosted.connect(_on_car_boosted)
	car.landed.connect(_on_car_landed)
	car.item_used.connect(items.on_item_used)
	car.snow_theme = track.theme == "snow"
	car.z = track.height_at(car.track_s)
	car.ground_h = car.z
	cars.append(car)
	return car


func is_racing() -> bool:
	return state == State.RACING


func _physics_process(dt: float) -> void:
	if online and _clock.is_valid():
		var t := (int(_clock.call()) - _start_at_ms) / 1000.0
		if state == State.COUNTDOWN:
			_set_countdown(3.0 + t)
		if state != State.FINISHED:
			race_time = t
		_place_remote_cars()
	else:
		match state:
			State.COUNTDOWN:
				_tick_countdown(dt)
			State.RACING, State.FINISHED:
				race_time += dt if state == State.RACING else 0.0
	_simulate(dt)
	if online:
		_send_states()
	_update_standings()
	if state == State.RACING:
		if online:
			_check_online_end()
		else:
			_check_race_end(dt)
	_update_audio()


func _process(delta: float) -> void:
	_shake = move_toward(_shake * pow(0.01, delta), 0.0, 2.0 * delta)
	if _shake > 0.05:
		_camera.offset = Vector2(randf_range(-1, 1), randf_range(-1, 1)) * _shake
	else:
		_camera.offset = Vector2.ZERO


func _tick_countdown(dt: float) -> void:
	_set_countdown(countdown_t + dt)


func _set_countdown(value: float) -> void:
	countdown_t = value
	var light := int(floor(countdown_t))
	if countdown_t >= 0.0 and light != _last_beep and light <= 3:
		_last_beep = light
		if not attract_mode:
			if light < 3:
				Sfx.beep(440.0, 0.2)
			else:
				Sfx.beep(880.0, 0.55)
	if countdown_t >= 3.0:
		state = State.RACING
		race_time = 0.0
		for car in cars:
			car.controls_locked = false


func _simulate(dt: float) -> void:
	for car in cars:
		if not car.local or car.gone:
			continue
		if car.driver:
			car.driver.update(car, self, dt)
		var proj := track.project(car.global_position, car.track_index)
		var surf := track.surface_at(car.global_position, proj["lateral"])
		var s: float = proj["s"]
		car.ground_slope = track.slope_at(s) * car.forward().dot(track.tangent_at(s))
		car.physics_step(dt, surf)
		_collide_walls(car)
	_collide_cars()
	items.step(dt)
	for car in cars:
		if car.gone:
			continue
		var proj := track.project(car.global_position, car.track_index)
		car.track_s = proj["s"]
		car.track_lateral = proj["lateral"]
		car.track_index = proj["index"]
		var section := track.section_at(car.track_s)
		car.on_deck = section == TrackData.Section.DECK
		car.in_tunnel = section == TrackData.Section.TUNNEL
		car.z_index = 10 if car.on_deck else 0
		if not car.local:
			car.update_fx(_skids_high if car.on_deck else _skids)
			continue
		car.vertical_step(dt, track.height_at(car.track_s))
		_update_checkpoints(car)
		car.update_fx(_skids_high if car.on_deck else _skids)
	_markers.queue_redraw()


func _collide_walls(car: Car) -> void:
	var proj := track.project(car.global_position, car.track_index)
	var lat: float = proj["lateral"]
	var limit := track.wall_distance_at(float(proj["s"])) - Car.RADIUS
	if absf(lat) <= limit:
		return
	var closest: Vector2 = proj["closest"]
	var n := (car.global_position - closest).normalized()
	if n == Vector2.ZERO:
		return
	car.global_position -= n * (absf(lat) - limit)
	var vn := car.velocity.dot(n)
	if vn > 0.0:
		var tangential := car.velocity - n * vn
		car.velocity = tangential * car.wall_friction - n * vn * car.wall_restitution
		# Glancing blows twist the car a little.
		car.spin += clampf(car.forward().cross(n) * vn * 0.012, -3.0, 3.0)
		if vn > 70.0:
			_spawn_burst(car.global_position + n * Car.RADIUS, Color(0.75, 0.55, 0.35), 14, vn * 0.6, 0.5)
			if not attract_mode:
				Sfx.thud(clampf(vn / 250.0, 0.2, 1.0))
			if vn > hard_hit_speed and car.is_human:
				add_shake(3.0)


func _collide_cars() -> void:
	for i in cars.size():
		for j in range(i + 1, cars.size()):
			var a: Car = cars[i]
			var b: Car = cars[j]
			if a.gone or b.gone:
				continue
			if a.local and b.local:
				_collide_local(a, b)
			elif a.local or b.local:
				_collide_remote(a if a.local else b, b if a.local else a)


## Both cars simulated here (offline, or online computer cars on the host).
func _collide_local(a: Car, b: Car) -> void:
	if absf(a.z - b.z) > 16.0:
		return  # one is on the bridge, the other underneath (or mid-jump)
	var c := CarContact.collide_pair(a.global_position, a.velocity, a.forward(),
			b.global_position, b.velocity, b.forward())
	if not c["hit"]:
		return
	a.global_position += c["push_a"]
	b.global_position += c["push_b"]
	a.velocity += c["dv_a"]
	b.velocity += c["dv_b"]
	a.spin += c["spin_a"]
	b.spin += c["spin_b"]
	_contact_fx(a.global_position + (c["normal"] as Vector2) * Car.RADIUS, c["strength"])


## Online: our car against a car on another device, placed where it most
## likely is right now. Our car takes its half here; the other half is sent
## to the other device as a bump. BumpBook keeps each contact counted once.
func _collide_remote(mine: Car, other: Car) -> void:
	var buf: SnapshotBuffer = remote_buffers.get(other.car_index)
	if buf == null or other.net_stale:
		return
	# The shared race clock already says "now" on every device: no latency
	# correction on top (that would count the delay twice).
	var now := race_ms()
	if buf.is_stale(now):
		return
	var pose := buf.extrapolated(now)
	if absf(mine.z - float(pose["z"])) > 16.0:
		return
	var other_fwd := Vector2.RIGHT.rotated(float(pose["angle"]))
	var c := CarContact.collide_pair(mine.global_position, mine.velocity, mine.forward(),
			pose["pos"], pose["vel"], other_fwd)
	if not c["hit"]:
		return
	mine.global_position += c["push_a"]
	if c["strength"] <= 0.0 or not _bumps.local_is_new(mine.car_index, other.car_index, race_ms()):
		_bumps.still_touching(mine.car_index, other.car_index, race_ms())
		return
	_bumps.note_local(mine.car_index, other.car_index, race_ms())
	bumps_taken += 1
	mine.velocity += c["dv_a"]
	mine.spin += c["spin_a"]
	bump_out.emit(NetCodec.encode_bump(other.car_index, mine.car_index, c["dv_b"], c["spin_b"], race_ms()))
	_contact_fx(mine.global_position + (c["normal"] as Vector2) * Car.RADIUS, c["strength"])


## Online: another device saw our car get hit.
func apply_bump(d: Dictionary) -> void:
	var target: int = d.get("target", -1)
	var source: int = d.get("source", -1)
	if target < 0 or target >= cars.size() or source < 0 or source >= cars.size():
		return
	var car := cars[target]
	if not car.local or not _bumps.should_apply_remote(target, source, int(d.get("race_ms", race_ms())), race_ms()):
		return
	var dv: Vector2 = d["impulse"]
	bumps_taken += 1
	car.velocity += dv
	car.spin += float(d["spin"])
	_contact_fx(car.global_position - dv.normalized() * Car.RADIUS, dv.length() * 2.0 / (1.0 + CarContact.RESTITUTION))


func _contact_fx(hit_pos: Vector2, strength: float) -> void:
	if strength > 60.0:
		_spawn_burst(hit_pos, Color(1.0, 0.85, 0.3), 10, strength * 0.8, 0.35)
		_spawn_burst(hit_pos, Color(0.7, 0.5, 0.32), 10, strength * 0.4, 0.6)
		if not attract_mode:
			Sfx.thud(clampf(strength / 220.0, 0.2, 1.0))
	if strength > hard_hit_speed and not attract_mode:
		add_shake(4.0)
		if not online:
			hitstop(0.06)   # online it would knock this device off the shared race clock


## Race time in whole milliseconds (online: the shared race clock).
func race_ms() -> int:
	return int(race_time * 1000.0)


func _update_checkpoints(car: Car) -> void:
	if car.finished:
		return
	var sector := track.checkpoint_sector(car.track_s)
	if sector != car.next_checkpoint:
		return
	car.next_checkpoint = (car.next_checkpoint + 1) % TrackData.CHECKPOINT_COUNT
	if sector != 0:
		return
	# Crossed the start/finish line in the right order.
	car.laps_completed += 1
	if car.laps_completed == 0:
		car.lap_start_time = race_time
		return
	var lap_time := race_time - car.lap_start_time
	car.lap_start_time = race_time
	car.best_lap = minf(car.best_lap, lap_time)
	car.on_lap_completed()
	if car.laps_completed >= total_laps:
		finish_car(car)
	elif not attract_mode and _is_players_own(car):
		Sfx.lap_chime()


## The car this device's player hears fanfares for: any human offline, only
## your own car online.
func _is_players_own(car: Car) -> bool:
	return car.is_you if online else car.is_human


func finish_car(car: Car) -> void:
	car.finished = true
	car.item = ItemIcons.Kind.NONE
	car.finish_time = race_time
	finish_order.append(car)
	var ai := AIDriver.new(0.8)
	ai.cruise = true
	car.driver = ai
	if not attract_mode and _is_players_own(car):
		Sfx.finish_fanfare()
	if online:
		finish_out.emit(car.car_index, race_time)
		if car.owner_pid != "":
			_player_done[car.car_index] = race_time


func _update_standings() -> void:
	for car in cars:
		var last_cp := (car.next_checkpoint - 1 + TrackData.CHECKPOINT_COUNT) % TrackData.CHECKPOINT_COUNT
		var sector_len := track.length / TrackData.CHECKPOINT_COUNT
		var frac := 0.0
		if track.checkpoint_sector(car.track_s) == last_cp:
			frac = (track.wrap_s(car.track_s) - last_cp * sector_len) / track.length
		car.progress = car.laps_completed + float(last_cp) / TrackData.CHECKPOINT_COUNT + frac
	var order := cars.duplicate()
	order.sort_custom(_rank_less)
	for i in order.size():
		order[i].place = i + 1


func _rank_less(a: Car, b: Car) -> bool:
	if a.finished and b.finished:
		return finish_order.find(a) < finish_order.find(b)
	if a.finished != b.finished:
		return a.finished
	return a.progress > b.progress


func _check_race_end(dt: float) -> void:
	var humans_done := true
	var all_done := true
	for car in cars:
		if not car.finished:
			all_done = false
			if car.is_human:
				humans_done = false
	if human_count > 0 and humans_done and _end_timer < 0.0:
		_end_timer = 2.5
	elif human_count == 0 and finish_order.size() > 0 and _end_timer < 0.0:
		_end_timer = 25.0   # AI-only: let the pack come home.
	if all_done and _end_timer > 1.5:
		_end_timer = 1.5
	if _end_timer >= 0.0:
		_end_timer -= dt
		if _end_timer <= 0.0:
			state = State.FINISHED
			race_finished.emit(get_results())


func get_results() -> Array:
	var order := cars.duplicate()
	order.sort_custom(_rank_less)
	var res: Array = []
	for car in order:
		res.append({
			"place": car.place,
			"car": car.car_index,
			"name": car.display_name if car.display_name != "" else GameConfig.CAR_NAMES[car.car_index],
			"you": car.is_you,
			"online": online,
			"color": car.body_color,
			"human": car.is_human,
			"player": car.player_num,
			"finished": car.finished,
			"time": car.finish_time,
			"best_lap": car.best_lap,
			"laps": maxi(car.laps_completed, 0),
		})
	return res


func standings() -> Array[Car]:
	var order: Array[Car] = cars.duplicate()
	order.sort_custom(_rank_less)
	return order


# --------------------------------------------------------------------------
# Feedback helpers
# --------------------------------------------------------------------------

func add_shake(amount: float) -> void:
	_shake = maxf(_shake, amount)


func hitstop(duration: float) -> void:
	if _hitstop_active:
		return
	_hitstop_active = true
	Engine.time_scale = 0.08
	await get_tree().create_timer(duration, true, false, true).timeout
	Engine.time_scale = 1.0
	_hitstop_active = false


func _exit_tree() -> void:
	Engine.time_scale = 1.0


func spawn_burst(pos: Vector2, col: Color, amount: int, spd: float, life: float) -> void:
	_spawn_burst(pos, col, amount, spd, life)


func _spawn_burst(pos: Vector2, col: Color, amount: int, spd: float, life: float) -> void:
	var p := CPUParticles2D.new()
	p.position = pos
	p.amount = amount
	p.lifetime = life
	p.one_shot = true
	p.explosiveness = 1.0
	p.spread = 180.0
	p.gravity = Vector2.ZERO
	p.initial_velocity_min = spd * 0.3
	p.initial_velocity_max = spd
	p.damping_min = spd * 1.2
	p.damping_max = spd * 2.0
	p.scale_amount_min = 1.5
	p.scale_amount_max = 3.0
	var g := Gradient.new()
	g.set_color(0, col)
	g.set_color(1, Color(col.r, col.g, col.b, 0.0))
	p.color_ramp = g
	p.emitting = true
	_fx_layer.add_child(p)
	get_tree().create_timer(life + 0.3, false).timeout.connect(p.queue_free)


func _on_car_landed(car: Car, impact: float) -> void:
	if impact < 60.0:
		return
	var pal: Dictionary = TrackRenderer.PALETTES.get(track.theme, TrackRenderer.PALETTES["dirt"])
	var col := Color(0.95, 0.97, 1.0) if track.theme == "snow" else (pal["track"] as Color).lightened(0.2)
	_spawn_burst(car.global_position, col, int(clampf(impact / 12.0, 8.0, 28.0)), 60.0 + impact * 0.35, 0.6)
	if attract_mode:
		return
	Sfx.thud(clampf(impact / 320.0, 0.25, 1.0))
	if car.is_human and impact > 140.0:
		add_shake(clampf(impact / 70.0, 2.0, 5.0))


## Cars inside a tunnel (or under a bridge deck) are hidden by the overlay;
## draw a small ring in their colour so players never lose their car.
func _draw_markers() -> void:
	if online:
		_draw_name_tags()
	for car in cars:
		var hidden := car.in_tunnel
		if not hidden and not car.on_deck:
			hidden = _under_deck(car)
		if not hidden:
			continue
		var a := 0.9 if car.is_human else 0.45
		var p := car.global_position
		_markers.draw_arc(p, 9.0, 0.0, TAU, 20, Color(0, 0, 0, a * 0.6), 4.0)
		_markers.draw_arc(p, 9.0, 0.0, TAU, 20, Color(car.body_color, a), 2.0)
		_markers.draw_line(p + car.forward() * 6.0, p + car.forward() * 13.0, Color(car.body_color, a), 2.0)


## Online: player names above cars, and a YOU marker over your own.
func _draw_name_tags() -> void:
	var font := ThemeDB.fallback_font
	for car in cars:
		if car.gone:
			continue
		var p := car.global_position + Vector2(0, -16.0 - car.air_height())
		var text := "YOU" if car.is_you else car.display_name
		var size := 13 if car.is_you else 10
		var col := Color("ffd84a") if car.is_you else Color(1, 1, 1, 0.85 * car.modulate.a)
		var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		var at := p + Vector2(-w * 0.5, -4.0)
		_markers.draw_string_outline(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 3, Color(0, 0, 0, 0.8 * car.modulate.a))
		_markers.draw_string(font, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)
		if car.is_you:
			var tip := p + Vector2(0, 2)
			_markers.draw_colored_polygon(PackedVector2Array([tip, tip + Vector2(-5, -6), tip + Vector2(5, -6)]), col)


func _under_deck(car: Car) -> bool:
	for b in track.bridges:
		var s0: float = b["s0"]
		var s1: float = b["s1"]
		if car.z >= float(b["h"]) * 0.5:
			continue  # on the bridge itself (or its ramps), not underneath
		var span := fposmod(s1 - s0, track.length)
		# Find the deck point nearest the car and test if the car is beneath it.
		var steps := int(span / 12.0) + 1
		for k in steps + 1:
			var probe := s0 + span * float(k) / steps
			if car.global_position.distance_squared_to(track.point_at(probe)) < pow(track.half_width + 4.0, 2):
				return true
	return false


func _on_car_boosted(car: Car) -> void:
	_spawn_burst(car.global_position - car.forward() * 12.0, Color(0.75, 0.52, 0.32), 16, 120.0, 0.6)
	if attract_mode:
		return
	Sfx.whoosh(car.is_you if online else car.is_human)
	if car.is_human:
		add_shake(2.0)


# --------------------------------------------------------------------------
# Online
# --------------------------------------------------------------------------

## Online races end 2.5 s after every player finishes, or 30 s after the first
## one does, so one slow or stuck player can't hold everyone. -1 = not yet.
static func online_end_time(first_finish: float, all_done_at: float) -> float:
	if first_finish < 0.0:
		return -1.0
	var end := first_finish + 30.0
	if all_done_at >= 0.0:
		end = minf(end, all_done_at + 2.5)
	return end


func _check_online_end() -> void:
	if not online_host or _end_sent:
		return
	var first := -1.0
	var last := -1.0
	var all_done := true
	var players := 0
	for car in cars:
		if car.owner_pid == "" or car.gone:
			continue
		players += 1
		if _player_done.has(car.car_index):
			var t: float = _player_done[car.car_index]
			first = t if first < 0.0 else minf(first, t)
			last = maxf(last, t)
		else:
			all_done = false
	var end := online_end_time(first, last if all_done and players > 0 else -1.0)
	if end >= 0.0 and race_time >= end:
		_end_sent = true
		end_out.emit()


## States from another device (kind 1) or a bump on one of our cars (kind 2).
func receive(bytes: PackedByteArray) -> void:
	var d := NetCodec.decode(bytes)
	match d.get("kind", ""):
		"states":
			for s: Dictionary in d["states"]:
				var id: int = s["id"]
				if id < 0 or id >= cars.size():
					continue
				var car := cars[id]
				if car.local or car.gone:
					continue
				var was_finished := car.finished
				(remote_buffers[id] as SnapshotBuffer).push(int(d["race_ms"]), s)
				NetCodec.apply_visuals(car, s)
				if car.finished and not was_finished:
					finish_order.append(car)
					if car.owner_pid != "":
						_player_done[id] = race_time
		"bump":
			apply_bump(d)
		"item":
			items.receive(d)


## A player left: their car leaves the track for everyone.
func on_dropped(pid: String) -> void:
	for car in cars:
		if car.owner_pid == pid and pid != "":
			car.gone = true
			car.visible = false
			_player_done.erase(car.car_index)


## Remote cars are drawn a little in the past, smoothed between states.
func _place_remote_cars() -> void:
	var now := race_ms()
	for car in cars:
		if car.local or car.gone:
			continue
		var buf: SnapshotBuffer = remote_buffers[car.car_index]
		car.net_stale = buf.is_stale(now)
		car.modulate.a = 0.35 if car.net_stale else 1.0
		var s := buf.sample(now - SnapshotBuffer.DELAY_MS)
		if s.is_empty():
			continue
		car.global_position = s["pos"]
		car.rotation = s["angle"]
		car.velocity = s["vel"]
		car.z = s["z"]
		car.vz = s["vz"]


## 15 times a second (every 4th physics tick at 60 Hz).
func _send_states() -> void:
	_send_tick += 1
	if _send_tick % 4 != 0:
		return
	var states: Array = []
	for car in cars:
		if car.local and not car.gone:
			states.append(NetCodec.car_state(car))
	if not states.is_empty():
		states_out.emit(NetCodec.encode_states(race_ms(), states))


## Results from the relay's finish list: finishers by time, then the rest by
## how far they got. Cars whose players left are not listed.
func online_results(finishes: Array) -> Array:
	var times := {}
	for f: Dictionary in finishes:
		times[int(f["car"])] = float(f["time"])
	var order: Array[Car] = []
	for car in cars:
		# Players who left are dropped, unless they had already finished.
		if not car.gone or times.has(car.car_index):
			order.append(car)
	order.sort_custom(func(a: Car, b: Car) -> bool:
		var ta := times.has(a.car_index)
		var tb := times.has(b.car_index)
		if ta and tb:
			return times[a.car_index] < times[b.car_index]
		if ta != tb:
			return ta
		return a.progress > b.progress)
	var res: Array = []
	for i in order.size():
		var car := order[i]
		res.append({
			"place": i + 1,
			"car": car.car_index,
			"name": (car.display_name if car.display_name != "" else GameConfig.CAR_NAMES[car.car_index]) \
					+ (" (left)" if car.gone else ""),
			"you": car.is_you,
			"online": true,
			"color": car.body_color,
			"human": car.owner_pid != "",
			"player": car.player_num,
			"finished": times.has(car.car_index),
			"time": times.get(car.car_index, 0.0),
			"best_lap": car.best_lap,
			"laps": maxi(car.laps_completed, 0),
		})
	return res


func _update_audio() -> void:
	if attract_mode:
		Sfx.silence_engines()
		return
	var hiss := 0.0
	var voiced := _voiced_cars()
	for v in voiced.size():
		var car: Car = voiced[v]
		var spd01 := clampf(car.speed() / car.max_speed, 0.0, 1.4)
		var pan := (car.global_position.x - 640.0) / 640.0
		var loud := car.is_you if online else car.is_human
		Sfx.set_engine(v if online else car.car_index, spd01, car.is_boosting(), loud, car.in_throttle,
				car.airborne, pan)
		var soft := 0.4 if car.surface != TrackData.Surface.DIRT else 0.0
		hiss += (car.slip + soft * spd01) * (1.0 if loud else 0.4)
	Sfx.set_hiss(hiss)


## Cars given an engine voice. Offline: all four. Online: your car plus the
## three nearest to it (the synth has 4 voices).
func _voiced_cars() -> Array[Car]:
	if not online or my_car == null:
		return cars
	var others: Array[Car] = []
	for car in cars:
		if car != my_car and not car.gone:
			others.append(car)
	var at := my_car.global_position
	others.sort_custom(func(a: Car, b: Car) -> bool:
		return a.global_position.distance_squared_to(at) < b.global_position.distance_squared_to(at))
	var out: Array[Car] = [my_car]
	out.append_array(others.slice(0, 3))
	return out
