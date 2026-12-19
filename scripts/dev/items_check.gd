extends SceneTree
## Dev check: item rules (rolls, crate spots, rocket targeting and flight),
## the item network message, and a car's item state.
## Run: godot --headless --path . -s res://scripts/dev/items_check.gd

const K := ItemIcons.Kind

var _fails := 0
var _count := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# A runtime error aborts a section silently, so each one must report back.
	check(_rolls() == true, "roll section ran to the end")
	check(_crate_spots() == true, "crate spot section ran to the end")
	check(_targets() == true, "rocket target section ran to the end")
	check(_flight() == true, "rocket flight section ran to the end")
	check(_codec() == true, "codec section ran to the end")
	check(_car_items() == true, "car item section ran to the end")
	check(_icon_shapes() == true, "icon shape section ran to the end")
	print("[items_check] %d checks, %d failed" % [_count, _fails])
	print("[items_check] ", "PASS" if _fails == 0 else "FAIL")
	quit(0 if _fails == 0 else 1)


func check(ok: bool, what: String) -> void:
	_count += 1
	if not ok:
		_fails += 1
		print("[items_check] FAILED: ", what)


func _tally(place: int, count: int) -> Dictionary:
	var n := {K.OIL: 0, K.ROCKET: 0, K.SHIELD: 0, K.NITRO: 0}
	for i in 1000:
		var kind := ItemRules.roll(place, count, (i + 0.5) / 1000.0)
		n[kind] = n.get(kind, 0) + 1
	return n


func _rolls() -> bool:
	var lead := _tally(1, 4)
	var last := _tally(4, 4)
	check(lead.size() == 4 and last.size() == 4, "rolls only give the four items")
	for kind in [K.OIL, K.ROCKET, K.SHIELD, K.NITRO]:
		check(lead[kind] > 0 and last[kind] > 0, "every item can come up, front and back (%s)" % ItemIcons.name_of(kind))
	check(lead[K.SHIELD] + lead[K.OIL] > lead[K.ROCKET] + lead[K.NITRO], "the leader mostly gets defence (oil, shield)")
	check(last[K.ROCKET] + last[K.NITRO] > last[K.SHIELD] + last[K.OIL], "the last car mostly gets attack and speed")
	check(last[K.ROCKET] > lead[K.ROCKET], "rockets are likelier at the back")
	check(ItemRules.roll(1, 1, 0.5) != K.NONE, "a lone car still gets an item")
	check(ItemRules.roll(3, 8, 0.0) != K.NONE and ItemRules.roll(3, 8, 0.9999) != K.NONE, "the ends of the range give an item")
	return true


func _crate_spots() -> bool:
	for path in GameConfig.TRACKS:
		var t := TrackData.load_from_file(path)
		var spots := ItemRules.crate_spots(t)
		check(spots.size() == 6, "%s: two rows of three crates" % t.name)
		var rows := {}
		for p: Vector2 in spots:
			var proj := t.project(p)
			var s: float = proj["s"]
			check(absf(float(proj["lateral"])) < t.half_width - 8.0, "%s: crate on the dirt at %s" % [t.name, p])
			check(t.section_at(s) == TrackData.Section.OPEN, "%s: crate in the open (not on a deck or in a tunnel)" % t.name)
			check(absf(t.slope_at(s)) < 0.08, "%s: crate on flat ground (slope %.2f)" % [t.name, t.slope_at(s)])
			var near_ramp := false
			for r in t.ramps:
				if absf(t.arc_delta(float(r["s_lip"]), s)) < 90.0:
					near_ramp = true
			check(not near_ramp, "%s: crate not on a jump ramp" % t.name)
			check(t.checkpoint_sector(s) != 0 and t.checkpoint_sector(s) != TrackData.CHECKPOINT_COUNT - 1,
					"%s: crate away from the start line" % t.name)
			rows[snappedf(s, 1.0)] = true
		for i in spots.size():
			for j in range(i + 1, spots.size()):
				check(spots[i].distance_to(spots[j]) > 18.0, "%s: crates %d and %d don't overlap" % [t.name, i, j])
		check(rows.size() >= 2, "%s: crates in more than one row" % t.name)
	return true


func _car(i: int, progress: float) -> Car:
	var c := Car.new()
	c.car_index = i
	c.progress = progress
	return c


func _targets() -> bool:
	var len := 3000.0
	var me := _car(0, 1.20)
	var a := _car(1, 1.25)    # 150 px ahead
	var b := _car(2, 1.30)    # 300 px ahead
	var c := _car(3, 1.10)    # behind
	check(ItemRules.rocket_target(me, [me, a, b, c], len) == a, "targets the nearest car ahead")
	check(ItemRules.rocket_target(b, [me, a, b, c], len) == null, "the leader has no target")
	var far := _car(4, 1.60)  # 1200 px ahead: out of range
	check(ItemRules.rocket_target(b, [b, far], len) == null, "cars far ahead are out of range")
	a.gone = true
	check(ItemRules.rocket_target(me, [me, a, b, c], len) == b, "cars whose player left are skipped")
	b.finished = true
	check(ItemRules.rocket_target(me, [me, a, b, c], len) == null, "finished cars are not targets")
	for x in [me, a, b, c, far]:
		x.free()
	# A rocket with no target still turns onto a car just in its path.
	var shooter := _car(0, 0.0)
	var ahead := _car(1, 0.0)
	var behind := _car(2, 0.0)
	var beside := _car(3, 0.0)
	ahead.global_position = Vector2(100, 25)
	behind.global_position = Vector2(-60, 0)
	beside.global_position = Vector2(5, 60)
	var all := [shooter, ahead, behind, beside]
	check(ItemRules.car_in_path(Vector2.ZERO, 0.0, all, 0) == ahead, "a car just ahead and a little aside is in the path")
	check(ItemRules.car_in_path(Vector2.ZERO, PI, all, 0) == behind, "facing the other way, the car behind is")
	check(ItemRules.car_in_path(Vector2.ZERO, PI / 2.0, all, 3) == null, "the shooter itself is never in the path")
	ahead.global_position = Vector2(ItemRules.ROCKET_HOME + 30.0, 0)
	check(ItemRules.car_in_path(Vector2.ZERO, 0.0, [shooter, ahead], 0) == null, "a car far ahead isn't picked up yet")
	ahead.gone = true
	ahead.global_position = Vector2(50, 0)
	check(ItemRules.car_in_path(Vector2.ZERO, 0.0, [shooter, ahead], 0) == null, "a car whose player left isn't")
	for x in all:
		x.free()
	return true


## A rocket with no target follows the track without hitting the barrier,
## and one with a target closes in on it.
func _flight() -> bool:
	for path in GameConfig.TRACKS:
		var t := TrackData.load_from_file(path)
		for start_frac: float in [0.1, 0.45, 0.8]:
			var s0 := t.length * start_frac
			var r := {"pos": t.point_at(s0), "angle": t.tangent_at(s0).angle(), "s_index": -1}
			var crashed := false
			var travelled := 0.0
			for step in int(ItemRules.ROCKET_LIFE * 60.0):
				var before: Vector2 = r["pos"]
				ItemRules.rocket_step(r, null, t, 1.0 / 60.0)
				travelled += before.distance_to(r["pos"])
				if ItemRules.rocket_hits_wall(r, t):
					crashed = true
					break
			check(not crashed, "%s: a rocket from %.0f%% follows the track" % [t.name, start_frac * 100.0])
			check(travelled > ItemRules.ROCKET_SPEED * ItemRules.ROCKET_LIFE * 0.9, "%s: rocket keeps its speed" % t.name)
		# Homing: target 250 px ahead on the racing line, moving slower.
		var s1 := t.length * 0.3
		var target := _car(1, 0.0)
		target.global_position = t.point_at(s1 + 250.0) + t.normal_at(s1 + 250.0) * 15.0
		var rk := {"pos": t.point_at(s1), "angle": t.tangent_at(s1).angle(), "s_index": -1}
		var closest := INF
		var hint := int((s1 + 250.0) / t.ds)
		for step in 180:
			var ts := t.project(target.global_position, hint)
			hint = ts["index"]
			target.global_position += t.tangent_at(float(ts["s"])) * 200.0 / 60.0
			ItemRules.rocket_step(rk, target.global_position, t, 1.0 / 60.0, float(ts["s"]))
			closest = minf(closest, (rk["pos"] as Vector2).distance_to(target.global_position))
			if ItemRules.rocket_hits_wall(rk, t):
				break
		check(closest < ItemRules.ROCKET_HIT_R, "%s: rocket catches a car 250 px ahead (closest %.1f)" % [t.name, closest])
		# Untargeted (the leader's rocket), into the tightest corner: a car
		# parked on the line there is still hit.
		var bend := _tightest_bend(t)
		var parked := _car(2, 0.0)
		parked.global_position = t.point_at(bend)
		var ru := {"pos": t.point_at(bend - 300.0), "angle": t.tangent_at(bend - 300.0).angle(), "s_index": -1}
		var near := INF
		for step in 90:
			var seen: Car = ItemRules.car_in_path(ru["pos"], float(ru["angle"]), [parked], -1)
			ItemRules.rocket_step(ru, seen.global_position if seen else null, t, 1.0 / 60.0, bend if seen else -1.0)
			near = minf(near, (ru["pos"] as Vector2).distance_to(parked.global_position))
		check(near < ItemRules.ROCKET_HIT_R, "%s: an untargeted rocket hits a car in the tightest bend (closest %.1f)" % [t.name, near])
		parked.free()
		target.free()
		# Where the road crosses itself (bridge over road), a car on the other
		# road is close in space but far along the track: no dive at it.
		for b in t.bridges:
			var mid := float(b["s0"]) + fposmod(float(b["s1"]) - float(b["s0"]), t.length) * 0.5
			var below := _crossing_s(t, mid)
			if below < 0.0:
				continue
			var rb := {"pos": t.point_at(mid - 120.0), "angle": t.tangent_at(mid - 120.0).angle(), "s_index": -1}
			var hit_wall := false
			for step in 60:
				ItemRules.rocket_step(rb, t.point_at(below), t, 1.0 / 60.0, below)
				hit_wall = hit_wall or ItemRules.rocket_hits_wall(rb, t)
			check(not hit_wall, "%s: a rocket on the bridge ignores a car on the road below" % t.name)
	return true


## The s where the track turns hardest (away from bridges and tunnels).
func _tightest_bend(t: TrackData) -> float:
	var best := 0.0
	var best_turn := -1.0
	var k := 0.0
	while k < t.length:
		var turn := absf(t.turn_between(k - 30.0, 60.0))
		if turn > best_turn and t.section_at(k) == TrackData.Section.OPEN:
			best_turn = turn
			best = k
		k += 6.0
	return best


## The s of the other road passing under the deck point at `s`, or -1.
func _crossing_s(t: TrackData, s: float) -> float:
	var p := t.point_at(s)
	var best := -1.0
	var best_d := t.half_width
	var k := 0.0
	while k < t.length:
		if absf(t.arc_delta(k, s)) > 300.0 and t.point_at(k).distance_to(p) < best_d:
			best_d = t.point_at(k).distance_to(p)
			best = k
		k += 6.0
	return best


func _codec() -> bool:
	var bytes := NetCodec.encode_item(NetCodec.ITEM_ROCKET, 3, 6, 4097, Vector2(512.25, -40.5), 1.25, 98765)
	check(bytes.size() == NetCodec.ITEM_BYTES, "item message is %d bytes" % NetCodec.ITEM_BYTES)
	var d := NetCodec.decode(bytes)
	check(d.get("kind") == "item", "decodes as an item event")
	check(d.get("event") == NetCodec.ITEM_ROCKET and d.get("car") == 3 and d.get("a") == 6, "event, car and extra byte survive")
	check(d.get("id") == 4097, "id survives")
	check((d.get("pos", Vector2.ZERO) as Vector2).is_equal_approx(Vector2(512.25, -40.5)), "position survives")
	check(is_equal_approx(float(d.get("angle", 0.0)), 1.25), "angle survives")
	check(d.get("race_ms") == 98765, "race time survives")
	check(NetCodec.decode(bytes.slice(0, bytes.size() - 1)).is_empty(), "a short item message is dropped")
	var long := bytes.duplicate()
	long.append(0)
	check(NetCodec.decode(long).is_empty(), "a long item message is dropped")
	for ev in [NetCodec.ITEM_PICKUP, NetCodec.ITEM_OIL, NetCodec.ITEM_HIT]:
		var e := NetCodec.decode(NetCodec.encode_item(ev, 1, 2, 7, Vector2.ONE, 0.0, -5))
		check(e.get("event") == ev and e.get("race_ms") == -5, "event %d round trip" % ev)
	return true


func _car_items() -> bool:
	var c := Car.new()
	c.controls_locked = false
	check(c.item == K.NONE, "cars start with empty hands")
	check(c.give_item(K.ROCKET), "an empty-handed car takes an item")
	check(not c.give_item(K.OIL) and c.item == K.ROCKET, "a car holding an item can't take another")
	var used: Array = []
	c.item_used.connect(func(car: Car, kind: int) -> void: used.append(kind))
	c.in_fire = true
	c.physics_step(1.0 / 60.0, TrackData.Surface.DIRT)
	check(used == [K.ROCKET] and c.item == K.NONE, "FIRE uses the held item once")
	c.give_item(K.OIL)
	c.physics_step(1.0 / 60.0, TrackData.Surface.DIRT)
	check(used.size() == 1, "holding FIRE doesn't use the next item")
	c.in_fire = false
	c.physics_step(1.0 / 60.0, TrackData.Surface.DIRT)
	c.in_fire = true
	c.physics_step(1.0 / 60.0, TrackData.Surface.DIRT)
	check(used == [K.ROCKET, K.OIL], "a fresh press uses it")
	c.in_fire = false
	# Nitro refill fills the pips; shield goes up.
	c.nitro_pips = 0
	c.give_item(K.NITRO)
	c.use_item()
	check(c.nitro_pips == c.nitro_max_pips, "nitro refill fills the nitro bar")
	c.give_item(K.SHIELD)
	c.use_item()
	check(c.shield_time > 0.0, "shield goes up")
	# Hits: the shield blocks one, then the car spins out, then it's briefly immune.
	c.velocity = Vector2(250, 0)
	check(c.take_hit() == "blocked" and c.shield_time == 0.0, "a shield blocks one hit and is used up")
	check(c.take_hit() == "immune", "just after a block the car can drive through the rest of the slick")
	for i in 40:
		c.physics_step(1.0 / 60.0, TrackData.Surface.DIRT)
	c.velocity = Vector2(250, 0)
	check(c.take_hit() == "spun" and c.spun_time > 0.0, "an unshielded hit spins the car out")
	check(c.velocity.length() < 120.0, "a spin-out costs most of the speed")
	check(c.take_hit() == "immune", "a spinning car can't be hit again")
	c.in_throttle = 1.0
	var r0 := c.rotation
	var v0 := c.velocity.length()
	c.physics_step(1.0 / 60.0, TrackData.Surface.DIRT)
	check(c.velocity.length() <= v0 + 0.01, "no throttle while spun out")
	check(absf(c.rotation - r0) > 0.05, "the car spins")
	for i in 120:
		c.physics_step(1.0 / 60.0, TrackData.Surface.DIRT)
	check(c.spun_time == 0.0 and c.take_hit() == "spun", "after the spin and a short grace, it can be hit again")
	c.free()
	return true


## Filled shapes must not cross themselves, or Godot can't split them into
## triangles and drops them (with an error) at some sizes.
func _icon_shapes() -> bool:
	var bad: Array[String] = []
	for i in range(80, 801):
		var size := i / 10.0
		var shapes := ItemIcons.oil_drop_shapes(Vector2(640.37, 360.81), size)
		for k in shapes.size():
			if Geometry2D.triangulate_polygon(shapes[k]).is_empty():
				bad.append("%s at %.1f" % [["drop", "shade"][k], size])
	check(bad.is_empty(), "oil icon shapes split into triangles at every size (%d bad: %s)" % [bad.size(), ", ".join(bad.slice(0, 4))])
	return true
