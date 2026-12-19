class_name ItemWorld
extends Node2D
## Everything items put on the track: mystery crates, oil slicks and rockets.
## Owned by the Race, stepped once per physics tick after car contacts.
##
## Online, each device decides only what happens to the cars it simulates
## (its player's car; the computer cars on the host): pickups, oil and rocket
## hits on them are decided here and sent as item events; events from other
## devices just show their crates, slicks, rockets and explosions here.

const K := ItemIcons.Kind
const ROCKET_Z := 6.0           ## Flying height above the ground.

var race: Race
var crates: Array[Dictionary] = []    ## {pos, back_at} (back_at < 0: on the track)
var slicks: Array[Dictionary] = []    ## {id, pos, until, seed}
var rockets: Array[Dictionary] = []   ## {id, car, target, pos, angle, s_index, s, until, puff}
## Messages for the player(s) on this device: {text, color, until}.
var banners: Array[Dictionary] = []
## Counts for this race (self-test and tuning): pickups, rockets, slicks, spins, blocks.
var stats := {"pickups": 0, "rockets": 0, "slicks": 0, "spins": 0, "blocks": 0}

var _rng := RandomNumberGenerator.new()
var _counter := 0
var _rocket_layer: Node2D
var _clock := 0.0


func setup(r: Race) -> void:
	race = r
	name = "Items"
	z_index = -4   # above skid marks, below cars
	_rng.randomize()
	for p in ItemRules.crate_spots(race.track):
		crates.append({"pos": p, "back_at": -1.0})
	_rocket_layer = Node2D.new()
	_rocket_layer.name = "Rockets"
	_rocket_layer.z_index = 6     # relative: above cars and ground FX
	_rocket_layer.draw.connect(_draw_rockets)
	add_child(_rocket_layer)


func crate_ready(i: int) -> bool:
	return float(crates[i]["back_at"]) < 0.0


func _process(delta: float) -> void:
	_clock += delta
	queue_redraw()
	_rocket_layer.queue_redraw()


# --------------------------------------------------------------------------
# Simulation
# --------------------------------------------------------------------------

func step(dt: float) -> void:
	var now := race.race_time
	for c in crates:
		if float(c["back_at"]) >= 0.0 and now >= float(c["back_at"]):
			c["back_at"] = -1.0
	slicks = slicks.filter(func(o: Dictionary) -> bool: return now < float(o["until"]))
	banners = banners.filter(func(b: Dictionary) -> bool: return now < float(b["until"]))
	if race.state == Race.State.RACING:
		for car in race.cars:
			if not car.local or car.gone:
				continue
			_check_crates(car)
			_check_slicks(car)
	_step_rockets(dt)


func _on_ground(car: Car) -> bool:
	return not car.airborne and car.air_height() < 4.0


func _check_crates(car: Car) -> void:
	if car.item != K.NONE or car.finished or not _on_ground(car) or car.on_deck:
		return
	for i in crates.size():
		var c := crates[i]
		if float(c["back_at"]) >= 0.0 or car.global_position.distance_to(c["pos"]) > ItemRules.PICKUP_R:
			continue
		var kind := ItemRules.roll(car.place, race.cars.size(), _rng.randf())
		car.give_item(kind)
		stats["pickups"] += 1
		c["back_at"] = race.race_time + ItemRules.CRATE_RESPAWN
		race.spawn_burst(c["pos"], Color(1.0, 0.85, 0.35), 14, 110.0, 0.45)
		_send(NetCodec.ITEM_PICKUP, car.car_index, i, 0, c["pos"], 0.0)
		if _is_own(car):
			Sfx.item_pickup()
			_banner(ItemIcons.name_of(kind), ItemIcons.accent(kind), car)
		return


func _check_slicks(car: Car) -> void:
	if not _on_ground(car):
		return
	for o in slicks:
		if absf(car.z - float(o["z"])) > 16.0 or car.global_position.distance_to(o["pos"]) > ItemRules.OIL_R:
			continue
		var res := car.take_hit()
		if res == "immune":
			return
		_hit_fx(car, res, false)
		_send(NetCodec.ITEM_HIT, car.car_index, 3 if res == "blocked" else 2, int(o["id"]), car.global_position, 0.0)
		return


func _step_rockets(dt: float) -> void:
	var now := race.race_time
	var keep: Array[Dictionary] = []
	for r in rockets:
		var target: Car = null
		var t_idx := int(r["target"])
		if t_idx >= 0 and t_idx < race.cars.size() and not race.cars[t_idx].gone:
			target = race.cars[t_idx]
		else:
			target = ItemRules.car_in_path(r["pos"], float(r["angle"]), race.cars, int(r["car"]))
		ItemRules.rocket_step(r, target.global_position if target else null, race.track, dt,
				target.track_s if target else -1.0)
		if now >= float(r["until"]) or ItemRules.rocket_hits_wall(r, race.track):
			_explode(r["pos"], false)
			continue
		var hit := _rocket_victim(r)
		if hit != null:
			if hit.local:
				var res := hit.take_hit()
				if res != "immune":
					_hit_fx(hit, res, true)
					_send(NetCodec.ITEM_HIT, hit.car_index, 3 if res == "blocked" else 1, int(r["id"]), hit.global_position, 0.0)
					_shooter_banner(int(r["car"]), res)
				else:
					_explode(r["pos"], false)
			else:
				# Someone else's car: its device decides; show the bang now.
				_explode(r["pos"], false)
			continue
		r["puff"] = float(r["puff"]) - dt
		if float(r["puff"]) <= 0.0:
			r["puff"] = 0.05
			race.spawn_burst(r["pos"] - Vector2.from_angle(float(r["angle"])) * 10.0, Color(0.75, 0.75, 0.75, 0.6), 2, 20.0, 0.5)
		keep.append(r)
	rockets = keep


func _rocket_victim(r: Dictionary) -> Car:
	var pos: Vector2 = r["pos"]
	var h := race.track.height_at(float(r["s"]))
	for car in race.cars:
		if car.gone or car.car_index == int(r["car"]) or car.net_stale:
			continue
		if absf(car.z - h) > 16.0:
			continue
		if car.global_position.distance_to(pos) < ItemRules.ROCKET_HIT_R:
			return car
	return null


## A car this device simulates used an item.
func on_item_used(car: Car, kind: int) -> void:
	match kind:
		K.OIL:
			var p := car.global_position - car.forward() * 30.0
			var id := _new_id(car)
			_add_slick(id, p, car.z)
			stats["slicks"] += 1
			_send(NetCodec.ITEM_OIL, car.car_index, 0, id, p, 0.0)
			if not race.attract_mode:
				Sfx.splat(_is_own(car))
		K.ROCKET:
			var target := ItemRules.rocket_target(car, race.cars, race.track.length)
			var p := car.global_position + car.forward() * 20.0
			var id := _new_id(car)
			_add_rocket(id, car.car_index, target.car_index if target else -1, p, car.rotation)
			stats["rockets"] += 1
			_send(NetCodec.ITEM_ROCKET, car.car_index, target.car_index if target else 255, id, p, car.rotation)
			if not race.attract_mode:
				Sfx.whoosh(_is_own(car))
		K.SHIELD:
			if _is_own(car):
				Sfx.shield_up()
		K.NITRO:
			if _is_own(car):
				Sfx.item_pickup()


func _new_id(car: Car) -> int:
	_counter = (_counter + 1) % 2048
	return (car.car_index << 11) | _counter


## `z`: height it lies at (a bridge deck is above the road beneath); -1 =
## the track height there (slicks from other devices).
func _add_slick(id: int, p: Vector2, z: float = -1.0) -> void:
	if z < 0.0:
		var proj := race.track.project(p)
		z = race.track.height_at(float(proj["s"]))
	slicks.append({"id": id, "pos": p, "z": z, "until": race.race_time + ItemRules.OIL_LIFE, "seed": id})


func _add_rocket(id: int, shooter: int, target: int, p: Vector2, angle: float) -> void:
	rockets.append({"id": id, "car": shooter, "target": target, "pos": p, "angle": angle,
		"s_index": -1, "s": race.track.project(p)["s"], "until": race.race_time + ItemRules.ROCKET_LIFE, "puff": 0.0})


# --------------------------------------------------------------------------
# Online
# --------------------------------------------------------------------------

func _send(event: int, car: int, a: int, id: int, pos: Vector2, angle: float) -> void:
	if race.online:
		race.item_out.emit(NetCodec.encode_item(event, car, a, id, pos, angle, race.race_ms()))


## An item event from another device.
func receive(d: Dictionary) -> void:
	var car := int(d["car"])
	match int(d["event"]):
		NetCodec.ITEM_PICKUP:
			var i := int(d["a"])
			if i >= 0 and i < crates.size():
				crates[i]["back_at"] = race.race_time + ItemRules.CRATE_RESPAWN
				race.spawn_burst(crates[i]["pos"], Color(1.0, 0.85, 0.35), 14, 110.0, 0.45)
		NetCodec.ITEM_OIL:
			_add_slick(int(d["id"]), d["pos"])
		NetCodec.ITEM_ROCKET:
			var target := int(d["a"])
			_add_rocket(int(d["id"]), car, target if target < race.cars.size() else -1, d["pos"], float(d["angle"]))
			# Catch up with where it is by now on the shared clock.
			var r: Dictionary = rockets[-1]
			r["until"] = float(r["until"]) - (race.race_ms() - int(d["race_ms"])) / 1000.0
			var behind := clampf((race.race_ms() - int(d["race_ms"])) / 1000.0, 0.0, 0.5)
			while behind > 0.0:
				ItemRules.rocket_step(r, null, race.track, minf(behind, 1.0 / 60.0))
				behind -= 1.0 / 60.0
		NetCodec.ITEM_HIT:
			var how := int(d["a"])
			var shooter := -1
			if how == 1 or how == 3:
				for r in rockets:
					if int(r["id"]) == int(d["id"]):
						shooter = int(r["car"])
				rockets = rockets.filter(func(r: Dictionary) -> bool: return int(r["id"]) != int(d["id"]))
			if car >= 0 and car < race.cars.size():
				var victim := race.cars[car]
				_hit_fx(victim, "blocked" if how == 3 else "spun", how != 2)
				if shooter >= 0:
					_shooter_banner(shooter, "blocked" if how == 3 else "spun")


# --------------------------------------------------------------------------
# Feedback
# --------------------------------------------------------------------------

func _is_own(car: Car) -> bool:
	if race.attract_mode:
		return false
	return car.is_you if race.online else car.is_human


func _banner(text: String, col: Color, car: Car = null) -> void:
	if race.attract_mode:
		return
	if car != null and not race.online and race.human_count > 1:
		text = "P%d  %s" % [car.player_num, text]
	banners.append({"text": text, "color": col, "until": race.race_time + 1.6})


func _shooter_banner(shooter: int, res: String) -> void:
	if shooter < 0 or shooter >= race.cars.size() or not _is_own(race.cars[shooter]):
		return
	_banner("ROCKET HIT!" if res == "spun" else "BLOCKED", ItemIcons.accent(K.ROCKET), race.cars[shooter])


func _hit_fx(car: Car, res: String, rocket: bool) -> void:
	stats["blocks" if res == "blocked" else "spins"] += 1
	if rocket:
		_explode(car.global_position, _is_own(car))
	elif not race.attract_mode:
		Sfx.splat(_is_own(car))
	if res == "blocked":
		race.spawn_burst(car.global_position, Color(0.5, 0.8, 1.0), 18, 140.0, 0.5)
		if _is_own(car):
			_banner("BLOCKED!", ItemIcons.accent(K.SHIELD), car)
	elif _is_own(car):
		_banner("SPUN OUT!" if not rocket else "HIT BY A ROCKET!", Color("ff6b5e"), car)
		race.add_shake(4.0)


func _explode(pos: Vector2, big: bool) -> void:
	race.spawn_burst(pos, Color(1.0, 0.75, 0.25), 22, 170.0, 0.45)
	race.spawn_burst(pos, Color(0.35, 0.33, 0.32, 0.8), 14, 70.0, 0.9)
	if not race.attract_mode:
		Sfx.thud(1.0 if big else 0.6)
	if big:
		race.add_shake(5.0)


# --------------------------------------------------------------------------
# Drawing
# --------------------------------------------------------------------------

func _draw() -> void:
	var now := race.race_time if race else 0.0
	for o in slicks:
		var left := float(o["until"]) - now
		ItemIcons.draw_slick(self, o["pos"], 17.0, int(o["seed"]), clampf(left / 1.5, 0.0, 1.0))
	for i in crates.size():
		if not crate_ready(i):
			continue
		var bob := sin(_clock * 3.0 + i) * 1.5
		ItemIcons.draw_crate(self, (crates[i]["pos"] as Vector2) + Vector2(0, bob), 16.0, fposmod(_clock * 0.5 + i * 0.17, 1.0),
				0.7 + 0.3 * sin(_clock * 4.0 + i))


func _draw_rockets() -> void:
	for r in rockets:
		ItemIcons.draw_rocket(_rocket_layer, r["pos"], 26.0, float(r["angle"]))
