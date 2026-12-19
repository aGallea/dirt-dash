extends Node
## Dev check: game clients against a local relay. Runs inside the game (main.gd
## adds it for `-- --online-check=ws://localhost:8788`), so autoloads exist.
## Start the relay with: cd server && node test/run.mjs --with "<this command>"

var _fails := 0
var _count := 0


func check(ok: bool, what: String) -> void:
	_count += 1
	if not ok:
		_fails += 1
		print("[online_check] FAILED: ", what)


## Waits (in frames) until pred() is true or ms pass. Returns pred().
func until(pred: Callable, ms: int = 5000) -> bool:
	var end := Time.get_ticks_msec() + ms
	while not pred.call() and Time.get_ticks_msec() < end:
		await get_tree().process_frame
	return pred.call()


func session() -> NetSession:
	var s := NetSession.new()
	add_child(s)
	return s


func run(url: String) -> bool:
	check(await _units() == true, "units section ran to the end")
	check(await _sessions(url) == true, "session section ran to the end")
	check(await _race(url) == true, "race section ran to the end")
	check(await _handover(url) == true, "handover section ran to the end")
	print("[online_check] %d checks, %d failed" % [_count, _fails])
	print("[online_check] ", "PASS" if _fails == 0 else "FAIL")
	return _fails == 0


func _sessions(url: String) -> bool:
	var a := session()
	var code := a.create_room(url, "Asaf")
	check(code.length() == 4, "create returns a code")
	check(await until(func() -> bool: return a.players.size() == 1), "host sees itself in the lobby")
	var b := session()
	b.join_room(url, code, "Dana")
	check(await until(func() -> bool: return a.players.size() == 2 and b.players.size() == 2),
		"two sessions join and see each other")
	check(a.is_host() and not b.is_host(), "the creator is host")
	check(b.players.map(func(p: Dictionary) -> String: return p["name"]) == ["Asaf", "Dana"], "names in join order")

	var pid := b.pid
	b._debug_drop()
	check(await until(func() -> bool:
		return a.players.any(func(p: Dictionary) -> bool: return p["pid"] == pid and not p["connected"])),
		"a dropped player shows as disconnected")
	check(await until(func() -> bool:
		return a.players.any(func(p: Dictionary) -> bool: return p["pid"] == pid and p["connected"]), 6000),
		"a dropped player reconnects by itself")
	check(b.pid == pid and b.players.size() == 2, "reconnect keeps the same place")
	check(b.token != "" and SessionStore.load().get("token", "") == b.token, "the rejoin token is remembered")

	# A finish sent while reconnecting goes out once the connection is back.
	b._debug_drop()
	await get_tree().process_frame
	b.send_finish(1, 12.5)
	check(b._queued.size() == 1, "finish queued while disconnected")
	check(await until(func() -> bool: return b._queued.is_empty() and b.is_connected_to_room(), 6000),
		"queued finish sent after reconnecting")

	# Someone using only a player's public id doesn't get their place.
	var thief := session()
	var lost_as := [""]
	thief.identity_lost.connect(func(old: String) -> void: lost_as[0] = old)
	thief.join_room(url, code, "Thief", pid, "wrong-token")
	check(await until(func() -> bool: return lost_as[0] != ""), "a rejoin that isn't recognised reports identity_lost")
	check(thief.pid != pid and lost_as[0] == pid, "and gets a new place")
	thief.leave()

	var old := session()
	old.protocol = GameConfig.NET_PROTOCOL + 1
	var reasons: Array[String] = []
	old.refused.connect(func(r: String) -> void: reasons.append(r))
	old.join_room(url, code, "Old")
	check(await until(func() -> bool: return not reasons.is_empty()), "an old game version is refused")
	check(reasons == ["version"], "refused for version (got %s)" % [reasons])

	var lost := session()
	var failed := [false]
	lost.connection_failed.connect(func() -> void: failed[0] = true)
	lost.join_room("ws://localhost:1", "ABCD", "Nobody")
	check(await until(func() -> bool: return failed[0]), "unreachable server reports connection_failed")

	check(await until(func() -> bool: return a.clock.has_samples() and b.clock.has_samples(), 4000), "clock samples gathered in the lobby")
	check(a.clock.rtt_ms() < 1000, "local round trip is short (%d ms)" % a.clock.rtt_ms())
	check(absi(a.server_now_ms() - b.server_now_ms()) < 100, "both agree on server time")

	b.leave()
	check(await until(func() -> bool: return a.players.size() == 1), "leave removes the player at once")
	a.leave()
	return true


## One client's race, wired to its session the way the game does it.
func make_race(net: NetSession, start: Dictionary) -> Race:
	var r: Race = load("res://scenes/Race.tscn").instantiate()
	add_child(r)
	r.setup_online(GameConfig.TRACKS[int(start["track"])], int(start["laps"]), start["grid"],
			net.pid, net.is_host(), int(start["seed"]), null)
	r.start_online(int(start["start_at"]), net.server_now_ms)
	r.set_meta("link", RaceLink.new(net, r))
	if r.my_car:
		r.my_car.driver = AIDriver.new(0.97)   # drive itself, like the screenshot demo
	return r


func _two_in_a_room(url: String) -> Array[NetSession]:
	var a := session()
	var code := a.create_room(url, "Asaf")
	await until(func() -> bool: return a.players.size() == 1)
	var b := session()
	b.join_room(url, code, "Dana")
	await until(func() -> bool: return a.players.size() == 2 and b.players.size() == 2)
	await until(func() -> bool: return a.clock.has_samples() and b.clock.has_samples())
	return [a, b]


func _start(a: NetSession, b: NetSession, laps: int) -> Array:
	var starts := [{}, {}]
	var grab_a := func(s: Dictionary) -> void: starts[0] = s
	var grab_b := func(s: Dictionary) -> void: starts[1] = s
	a.race_started.connect(grab_a)
	b.race_started.connect(grab_b)
	a.send_settings(0, laps, 0)
	await until(func() -> bool: return int(b.settings.get("laps", 0)) == laps)
	a.send_start()
	await until(func() -> bool: return not starts[0].is_empty() and not starts[1].is_empty())
	a.race_started.disconnect(grab_a)
	b.race_started.disconnect(grab_b)
	return starts


func _race(url: String) -> bool:
	var pair: Array[NetSession] = await _two_in_a_room(url)
	var a := pair[0]
	var b := pair[1]
	var starts: Array = await _start(a, b, 3)
	check(not starts[0].is_empty() and not starts[1].is_empty(), "both clients get the start")
	if starts[0].is_empty() or starts[1].is_empty():
		return true
	var ra := make_race(a, starts[0])
	var rb := make_race(b, starts[1])
	check(ra.cars.size() == 2 and rb.cars.size() == 2, "two cars on each grid")
	check(ra.cars[0].local and not ra.cars[1].local and rb.cars[1].local and not rb.cars[0].local,
		"each client drives only its own car")

	# Countdown ends together (server time of the switch to RACING).
	var went := [-1, -1]
	await until(func() -> bool:
		if went[0] < 0 and ra.state == Race.State.RACING:
			went[0] = a.server_now_ms()
		if went[1] < 0 and rb.state == Race.State.RACING:
			went[1] = b.server_now_ms()
		return went[0] >= 0 and went[1] >= 0, 9000)
	check(went[0] >= 0 and absi(went[0] - went[1]) < 50, "countdown ends together (%d vs %d)" % went)

	# Each sees the other move: A's copy of car 1 trails B's real car 1 by the smoothing delay.
	var history := {}
	var t_end := Time.get_ticks_msec() + 3000
	while Time.get_ticks_msec() < t_end:
		await get_tree().physics_frame
		history[rb.race_ms()] = rb.cars[1].global_position
	var want_ms := ra.race_ms() - SnapshotBuffer.DELAY_MS
	var best_ms := -1
	for t: int in history:
		if best_ms < 0 or absi(t - want_ms) < absi(best_ms - want_ms):
			best_ms = t
	var seen: Vector2 = ra.cars[1].global_position
	var real: Vector2 = history[best_ms]
	check(rb.cars[1].global_position.distance_to(rb.track.grid_slot(1)["pos"]) > 100.0, "B's car actually drove")
	check(seen.distance_to(real) < 40.0, "A sees B's car where it was 100 ms ago (off by %.0f px)" % seen.distance_to(real))

	# A bump pushes both cars, once each.
	for r in [ra, rb]:
		var mine: Car = r.my_car
		mine.driver = null   # park: no driver, and no throttle left over from it
		mine.in_throttle = 0.0
		mine.in_steer = 0.0
		mine.in_nitro = false
		mine.velocity = Vector2.ZERO
	await get_tree().create_timer(0.4).timeout
	var slot: Dictionary = ra.track.grid_slot(6)
	var p: Vector2 = slot["pos"]
	var fwd := Vector2.RIGHT.rotated(float(slot["heading"]))
	# Same spot, same height: teleporting keeps the old height, and a big
	# height difference means "one on a bridge, one underneath" (no contact).
	var ground: float = ra.track.height_at(float(ra.track.project(p)["s"]))
	for r in [ra, rb]:
		var mine: Car = r.my_car
		mine.z = ground
		mine.vz = 0.0
		mine.airborne = false
	rb.my_car.global_position = p
	rb.my_car.velocity = Vector2.ZERO
	await get_tree().create_timer(0.5).timeout
	ra.my_car.global_position = p - fwd * 26.0
	ra.my_car.rotation = fwd.angle()
	ra.my_car.velocity = fwd * 150.0
	var counts := func(r: Race) -> int: return r.bumps_taken
	var a0: int = counts.call(ra)
	var b0: int = counts.call(rb)
	# Only the first contact: on a slope the stopped cars can roll into each other again later.
	await get_tree().create_timer(0.4).timeout
	check(counts.call(ra) - a0 == 1, "the bumping car is pushed back once (%d)" % (counts.call(ra) - a0))
	check(counts.call(rb) - b0 == 1, "the bumped car on the other device is pushed once (%d)" % (counts.call(rb) - b0))

	# Items between devices: a crate taken on A goes on B; A's oil appears on
	# B and spins B's car there (B decides); A's rocket hits B's car once.
	check(await _items(ra, rb) == true, "items section ran to the end")

	# Finish both, then the host ends the race and both see the same results.
	var ended := [[], []]
	var got_end := [false, false]
	a.race_ended.connect(func(f: Array) -> void:
		ended[0] = f
		got_end[0] = true)
	b.race_ended.connect(func(f: Array) -> void:
		ended[1] = f
		got_end[1] = true)
	ra.finish_car(ra.my_car)
	await get_tree().create_timer(0.3).timeout
	rb.finish_car(rb.my_car)
	check(await until(func() -> bool: return got_end[0] and got_end[1], 6000), "both clients get the race end")
	check(ended[0].size() == 2 and ended[0] == ended[1], "same results on both (%s)" % [ended[0]])
	if ended[0].size() == 2:
		check(int(ended[0][0]["car"]) == 0 and float(ended[0][0]["time"]) <= float(ended[0][1]["time"]), "results ordered by time")
		var res := ra.online_results(ended[0])
		check(res.size() == 2 and res[0]["name"] == "Asaf" and res[0]["you"], "A's results list A first, marked as you")
	check(await until(func() -> bool: return a.phase == "lobby" and b.phase == "lobby"), "back in the lobby")
	ra.queue_free()
	rb.queue_free()

	# Second race: a frozen device's car fades, then a leaver's car is removed.
	starts = await _start(a, b, 3)
	ra = make_race(a, starts[0])
	rb = make_race(b, starts[1])
	await until(func() -> bool: return ra.state == Race.State.RACING, 9000)
	await get_tree().create_timer(0.5).timeout
	check(not ra.cars[1].net_stale, "a live remote car is not faded")
	(rb.get_meta("link") as RaceLink).send_enabled = false
	check(await until(func() -> bool: return ra.cars[1].net_stale, 1500), "a frozen device's car fades")
	(rb.get_meta("link") as RaceLink).send_enabled = true
	check(await until(func() -> bool: return not ra.cars[1].net_stale, 1500), "it comes back when data resumes")
	b.leave()
	check(await until(func() -> bool: return ra.cars[1].gone, 3000), "a player who leaves mid-race disappears")
	check(not ra.cars[1].visible, "their car is hidden")
	ra.queue_free()
	rb.queue_free()
	a.leave()
	return true


func _put(r: Race, car: Car, s: float) -> void:
	car.global_position = r.track.point_at(s)
	car.rotation = r.track.tangent_at(s).angle()
	car.track_s = r.track.wrap_s(s)
	car.track_index = -1
	car.velocity = Vector2.ZERO
	car.z = r.track.height_at(s)
	car.ground_h = car.z
	car.vz = 0.0
	car.airborne = false


func _items(ra: Race, rb: Race) -> bool:
	var K := ItemIcons.Kind
	var A: Car = ra.my_car
	var B: Car = rb.my_car
	# Crate.
	var crate_s: float = ra.track.project(ra.items.crates[1]["pos"])["s"]
	_put(ra, A, crate_s)
	A.global_position = ra.items.crates[1]["pos"]
	check(await until(func() -> bool: return A.item != K.NONE, 1000), "A picks up a crate")
	check(await until(func() -> bool: return not rb.items.crate_ready(1), 1500), "the crate A took is gone on B too")
	# Oil, dropped by A far from both crates rows.
	var s0 := ra.track.length * 0.5
	_put(ra, A, s0)
	A.item = K.NONE
	A.give_item(K.OIL)
	A.use_item()
	var id: int = ra.items.slicks[-1]["id"]
	var slick_pos: Vector2 = ra.items.slicks[-1]["pos"]
	_put(ra, A, s0 + 400.0)   # out of the way
	check(await until(func() -> bool: return rb.items.slicks.any(func(o: Dictionary) -> bool: return int(o["id"]) == id), 1500),
		"A's oil slick appears on B")
	var a_spins: int = ra.items.stats["spins"]
	_put(rb, B, s0 - 30.0)
	B.global_position = slick_pos
	check(await until(func() -> bool: return B.spun_time > 0.0, 1000), "B's car spins on A's oil (decided on B)")
	_put(rb, B, s0 + 900.0)   # off the slick
	check(await until(func() -> bool: return int(ra.items.stats["spins"]) == a_spins + 1, 1500), "A hears about the spin once")
	check(rb.items.stats["spins"] == 1, "B counts its own spin once (%d)" % rb.items.stats["spins"])
	# Rocket: A behind B on the same stretch, B parked on the centre line.
	await get_tree().create_timer(2.0).timeout   # B's grace after the spin
	_put(rb, B, s0 + 900.0)
	_put(ra, A, s0 + 700.0)
	await get_tree().create_timer(0.4).timeout   # A sees B there
	var b_spins: int = rb.items.stats["spins"]
	A.give_item(K.ROCKET)
	A.use_item()
	var rid: int = ra.items.rockets[-1]["id"]
	check(await until(func() -> bool: return rb.items.rockets.any(func(r: Dictionary) -> bool: return int(r["id"]) == rid), 1000)
			or rb.items.stats["spins"] > b_spins, "A's rocket appears on B")
	check(await until(func() -> bool: return B.spun_time > 0.0, 2000), "A's rocket spins B's car")
	check(await until(func() -> bool: return ra.items.rockets.is_empty() and rb.items.rockets.is_empty(), 1500),
		"the rocket is gone on both (A %s, B %s)" % [ra.items.rockets, rb.items.rockets])
	check(rb.items.stats["spins"] == b_spins + 1, "the rocket hit B once (%d -> %d, blocks %d)" % [b_spins, rb.items.stats["spins"], rb.items.stats["blocks"]])
	await get_tree().create_timer(1.5).timeout
	return true


## Three players and one computer car: the host runs it, and when the host
## leaves mid-race the next host takes it over without it stopping.
func _handover(url: String) -> bool:
	var a := session()
	var code := a.create_room(url, "Asaf")
	await until(func() -> bool: return a.players.size() == 1)
	var b := session()
	b.join_room(url, code, "Dana")
	var c := session()
	c.join_room(url, code, "Noa")
	await until(func() -> bool: return a.players.size() == 3 and c.players.size() == 3)
	await until(func() -> bool: return b.clock.has_samples() and c.clock.has_samples())
	var starts := [{}, {}, {}]
	var nets: Array[NetSession] = [a, b, c]
	for k in 3:
		var kk := k
		nets[k].race_started.connect(func(st: Dictionary) -> void: starts[kk] = st, CONNECT_ONE_SHOT)
	a.send_settings(0, 5, 4)
	await until(func() -> bool: return int(c.settings.get("fill", 0)) == 4)
	a.send_start()
	check(await until(func() -> bool: return starts.all(func(st: Dictionary) -> bool: return not st.is_empty())),
		"three clients get the start")
	if starts.any(func(st: Dictionary) -> bool: return st.is_empty()):
		return true
	var ra := make_race(a, starts[0])
	var rb := make_race(b, starts[1])
	var rc := make_race(c, starts[2])
	check(ra.cars.size() == 4, "three players and a computer car (%d cars)" % ra.cars.size())
	if ra.cars.size() != 4:
		return true
	check(ra.cars[3].owner_pid == "" and ra.cars[3].local, "the host drives the computer car")
	await until(func() -> bool: return rc.state == Race.State.RACING, 9000)
	await get_tree().create_timer(1.0).timeout
	check(not rb.cars[3].local and not rc.cars[3].local, "non-hosts never simulate the computer car")
	check(rc.cars[3].global_position.distance_to(ra.cars[3].global_position) < 60.0,
		"others see the computer car where the host has it")

	# The host leaves mid-race.
	(ra.get_meta("link") as RaceLink).unlink()
	ra.queue_free()
	a.leave()
	check(await until(func() -> bool: return b.is_host(), 2000), "the next player becomes host")
	check(await until(func() -> bool: return rb.cars[3].local, 1500), "the new host takes over the computer car")
	check(not rc.cars[3].local, "other non-hosts still don't simulate it")
	# Watch it from the third device: it keeps moving, never stuck for long.
	var last := rc.cars[3].global_position
	var still_since := Time.get_ticks_msec()
	var longest := 0
	var moved := 0.0
	var end := Time.get_ticks_msec() + 2000
	while Time.get_ticks_msec() < end:
		await get_tree().process_frame
		var pos := rc.cars[3].global_position
		var now := Time.get_ticks_msec()
		if pos.distance_to(last) > 0.5:
			moved += pos.distance_to(last)
			last = pos
			still_since = now
		longest = maxi(longest, now - still_since)
	check(longest < 500, "the computer car never stops for long after the handover (%d ms)" % longest)
	check(moved > 100.0, "it keeps driving (%.0f px in 2 s)" % moved)
	check(not rc.cars[3].net_stale, "and isn't faded")
	rb.queue_free()
	rc.queue_free()
	b.leave()
	c.leave()
	return true


## Race rules that need no relay: a race built as one device would see it.
func _units() -> bool:
	var grid := [
		{"car": 0, "pid": "me", "name": "Me"},
		{"car": 1, "pid": "them", "name": "Them"},
		{"car": 2, "pid": null, "name": "CPU 1"},
	]
	var r: Race = load("res://scenes/Race.tscn").instantiate()
	add_child(r)
	r.setup_online(GameConfig.TRACKS[0], 3, grid, "me", false, 7, null)
	var mine := r.cars[0]
	var other := r.cars[1]

	# A bump that took a while to arrive is the same contact we already counted.
	r.race_time = 1.0
	r._bumps.note_local(0, 1, 1000)
	r.race_time = 1.3
	var before := r.bumps_taken
	r.apply_bump({"kind": "bump", "target": 0, "source": 1, "impulse": Vector2(40, 0), "spin": 0.0, "race_ms": 990})
	check(r.bumps_taken == before, "a late bump for a contact already counted isn't applied again")
	# A late bump for a new contact applies, and our own view of it doesn't count again.
	r.race_time = 2.3
	r.apply_bump({"kind": "bump", "target": 0, "source": 1, "impulse": Vector2(40, 0), "spin": 0.0, "race_ms": 2000})
	check(r.bumps_taken == before + 1, "a late bump for a new contact applies")
	check(not r._bumps.local_is_new(0, 1, 2350), "and our own sighting of it right after isn't a second bump")

	# Contact uses the shared clock: on a slow connection the other car's last
	# state (200 ms old) is still good enough to bump into.
	r.race_time = 5.0
	mine.global_position = Vector2(400, 300)
	mine.velocity = Vector2(120, 0)
	mine.z = 0.0
	var buf: SnapshotBuffer = r.remote_buffers[1]
	buf.clear()
	var st := NetCodec.car_state(other)
	st["pos"] = Vector2(415, 300)
	st["vel"] = Vector2(-60, 0)
	st["angle"] = PI
	st["z"] = 0.0
	st["vz"] = 0.0
	buf.push(4800, st)
	r.net_rtt_ms = 400
	other.net_stale = false
	var sent := [0]
	r.bump_out.connect(func(_b: PackedByteArray) -> void: sent[0] += 1)
	r._collide_remote(mine, other)
	check(sent[0] == 1, "contact with a car whose state is 200 ms old on a 400 ms connection")

	# A player who finished and then dropped out stays in the results.
	r.on_dropped("them")
	var res := r.online_results([{"car": 1, "time": 30.0}])
	var them: Array = res.filter(func(e: Dictionary) -> bool: return e["car"] == 1)
	check(them.size() == 1 and them[0]["finished"] and str(them[0]["name"]).ends_with("(left)"),
		"a finisher who left is listed, marked (left) (%s)" % [them])
	check(res[0]["car"] == 1, "and still wins")
	r.queue_free()

	# Losing host hands the computer cars back to whoever is host now.
	var h: Race = load("res://scenes/Race.tscn").instantiate()
	add_child(h)
	h.setup_online(GameConfig.TRACKS[0], 3, grid, "me", true, 7, null)
	check(h.cars[2].local, "as host we drive the computer car")
	h.set_owner_ai(false)
	check(not h.cars[2].local and h.remote_buffers.has(2) and not h.online_host,
		"after losing host the computer car becomes remote")
	h.set_owner_ai(true)
	check(h.cars[2].local and h.online_host, "and comes back if we become host again")
	h.queue_free()
	await get_tree().process_frame
	return true
