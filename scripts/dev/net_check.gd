extends SceneTree
## Dev check: online message format, shared clock, remote-car smoothing, bumps.
## Run: godot --headless --path . -s res://scripts/dev/net_check.gd

var _fails := 0
var _count := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# A runtime error aborts a section silently, so each one must report back.
	check(_codec() == true, "codec section ran to the end")
	check(_clock() == true, "clock section ran to the end")
	check(_snapshots() == true, "snapshot section ran to the end")
	check(_bumps() == true, "bump section ran to the end")
	check(_session_bits() == true, "session section ran to the end")
	check(_room_links() == true, "room link section ran to the end")
	print("[net_check] %d checks, %d failed" % [_count, _fails])
	print("[net_check] ", "PASS" if _fails == 0 else "FAIL")
	quit(0 if _fails == 0 else 1)


func check(ok: bool, what: String) -> void:
	_count += 1
	if not ok:
		_fails += 1
		print("[net_check] FAILED: ", what)


func _state(id: int, x: float) -> Dictionary:
	return {
		"id": id, "pos": Vector2(x, 200.5), "angle": -2.75, "vel": Vector2(-120.25, 33.0),
		"z": 12.5, "vz": -40.0, "throttle": 0.5, "steer": -1.0,
		"boosting": id == 1, "airborne": true, "finished": false, "on_deck": id == 2,
		"in_tunnel": false, "laps": -1 if id == 0 else 3, "checkpoint": 5,
	}


func _same_state(a: Dictionary, b: Dictionary) -> bool:
	for k in ["id", "boosting", "airborne", "finished", "on_deck", "in_tunnel", "laps", "checkpoint"]:
		if a[k] != b[k]:
			return false
	for k in ["angle", "z", "vz"]:
		if absf(float(a[k]) - float(b[k])) > 1e-3:
			return false
	for k in ["pos", "vel"]:
		if (a[k] as Vector2).distance_to(b[k]) > 1e-3:
			return false
	return absf(a["throttle"] - b["throttle"]) <= 1.0 / 127.0 and absf(a["steer"] - b["steer"]) <= 1.0 / 127.0


func _codec() -> bool:
	var states := [_state(0, 10.0), _state(1, 640.25), _state(2, 1270.0)]
	var d := NetCodec.decode(NetCodec.encode_states(123456, states))
	check(d.get("kind") == "states" and d.get("race_ms") == 123456, "states header round trip")
	var ok_all: bool = d.get("states", []).size() == 3
	for i in 3 if ok_all else 0:
		ok_all = ok_all and _same_state(states[i], d["states"][i])
	check(ok_all, "states round trip")
	var b := NetCodec.decode(NetCodec.encode_bump(4, 7, Vector2(-55.5, 20.25), 1.5, 99999))
	check(b.get("kind") == "bump" and b.get("target") == 4 and b.get("source") == 7
		and (b.get("impulse", Vector2.ZERO) as Vector2).distance_to(Vector2(-55.5, 20.25)) < 1e-3
		and is_equal_approx(b.get("spin", 0.0), 1.5) and b.get("race_ms") == 99999, "bump round trip")
	check(NetCodec.decode(PackedByteArray()).is_empty(), "empty bytes rejected")
	check(NetCodec.decode(PackedByteArray([9, 1, 2, 3])).is_empty(), "unknown kind rejected")
	var cut := NetCodec.encode_states(5, states)
	cut.resize(cut.size() - 3)
	check(NetCodec.decode(cut).is_empty(), "truncated states rejected")
	var bump_cut := NetCodec.encode_bump(1, 2, Vector2.ONE, 0.0, 1)
	bump_cut.resize(5)
	check(NetCodec.decode(bump_cut).is_empty(), "truncated bump rejected")
	var ten: Array = []
	for i in 10:
		ten.append(_state(i, i * 50.0))
	check(NetCodec.encode_states(1, ten).size() < 400, "10-car packet under 400 bytes")
	return true


func _clock() -> bool:
	var c := ClockSync.new()
	c.add_sample(0, 1100, 200)
	c.add_sample(1000, 2050, 1100)
	check(c.offset_ms() == 1000, "clock offset from lowest round trip (got %d)" % c.offset_ms())
	check(c.rtt_ms() == 100, "round trip is the lowest seen")
	check(c.server_now_ms(5000) == 6000, "server time from local time")
	# The relay's clock is milliseconds since 1970: far beyond 32-bit numbers.
	var big := ClockSync.new()
	big.add_sample(1000, 1797605212250, 1080)
	check(big.server_now_ms(2000) == 1797605213210, "real server timestamps don't overflow (got %d)" % big.server_now_ms(2000))
	return true


func _snap(t: int, x: float, vx: float = 0.0, angle: float = 0.0) -> Dictionary:
	var s := _state(3, x)
	s["pos"] = Vector2(x, 0)
	s["vel"] = Vector2(vx, 0)
	s["angle"] = angle
	s["z"] = 0.0
	s["vz"] = 0.0
	return s


func _snapshots() -> bool:
	var b := SnapshotBuffer.new()
	check(b.sample(0).is_empty(), "empty buffer samples nothing")
	b.push(0, _snap(0, 0.0))
	b.push(100, _snap(100, 100.0))
	check((b.sample(50)["pos"] as Vector2).distance_to(Vector2(50, 0)) < 0.01, "interpolates between snapshots")

	var a := SnapshotBuffer.new()
	a.push(0, _snap(0, 0.0, 0.0, 3.1))
	a.push(100, _snap(100, 0.0, 0.0, -3.1))
	check(absf(absf(float(a.sample(50)["angle"])) - PI) < 0.05, "angle takes the short way round")

	var e := SnapshotBuffer.new()
	e.push(0, _snap(0, 0.0, 100.0))
	e.push(100, _snap(100, 100.0, 100.0))
	check((e.sample(200)["pos"] as Vector2).distance_to(Vector2(110, 0)) < 0.01, "extrapolates along velocity")
	check((e.sample(1000)["pos"] as Vector2).distance_to(Vector2(125, 0)) < 0.01, "extrapolation stops at 250 ms")
	check(not e.is_stale(300) and e.is_stale(400), "stale once extrapolation runs out")
	check((e.extrapolated(150)["pos"] as Vector2).distance_to(Vector2(105, 0)) < 0.01, "extrapolated() for collisions")

	# Gap then resume: never slide across the gap (that could pass through walls).
	e.push(3100, _snap(3100, 500.0, 100.0))
	check((e.sample(1500)["pos"] as Vector2).distance_to(Vector2(125, 0)) < 0.01, "holds during a gap")
	check((e.sample(3050)["pos"] as Vector2).distance_to(Vector2(125, 0)) < 0.01, "no slide across a gap")
	check((e.sample(3100)["pos"] as Vector2).distance_to(Vector2(500, 0)) < 0.01, "jumps to new data after a gap")
	check(not e.is_stale(3150), "fresh again after resume")

	var o := SnapshotBuffer.new()
	o.push(100, _snap(100, 100.0))
	o.push(50, _snap(50, 999.0))
	check(o.newest_ms() == 100 and (o.sample(50)["pos"] as Vector2).distance_to(Vector2(100, 0)) < 0.01, "out-of-order snapshot ignored")
	return true


func _v(a: Vector2, b: Vector2) -> bool:
	return a.distance_to(b) < 0.01


func _bumps() -> bool:
	# Numbers worked out from Race._collide_cars as it was before the refactor:
	# a at (0,0) going right at 100, b at (12,9) going left at 50 -> n = (0.8, 0.6),
	# closing speed 120, impulse 1.55 * 120 * 0.5 = 93, overlap 5.
	var r := CarContact.collide_pair(Vector2.ZERO, Vector2(100, 0), Vector2.RIGHT,
			Vector2(12, 9), Vector2(-50, 0), Vector2.LEFT)
	check(r["hit"], "overlapping cars hit")
	check(_v(r["push_a"], Vector2(-2, -1.5)) and _v(r["push_b"], Vector2(2, 1.5)), "overlap split evenly")
	check(_v(r["dv_a"], Vector2(-74.4, -55.8)) and _v(r["dv_b"], Vector2(74.4, 55.8)), "impulse matches offline formula")
	check(is_equal_approx(r["spin_a"], 0.72) and is_equal_approx(r["spin_b"], 0.72), "spin matches offline formula")
	check(is_equal_approx(r["strength"], 120.0), "strength is the closing speed")
	var apart := CarContact.collide_pair(Vector2.ZERO, Vector2.ZERO, Vector2.RIGHT, Vector2(30, 0), Vector2.ZERO, Vector2.RIGHT)
	check(not apart["hit"], "cars 30 px apart don't touch")
	var opening := CarContact.collide_pair(Vector2.ZERO, Vector2(-10, 0), Vector2.RIGHT, Vector2(15, 0), Vector2(10, 0), Vector2.RIGHT)
	check(opening["hit"] and _v(opening["dv_a"], Vector2.ZERO) and opening["strength"] == 0.0, "separating cars: no impulse")

	# Head-on: both devices see the contact; each car's speed changes exactly once.
	var dev_a := BumpBook.new()   # owns car 0
	var dev_b := BumpBook.new()   # owns car 1
	var changes := {0: 0, 1: 0}
	if dev_a.local_is_new(0, 1, 1000):
		dev_a.note_local(0, 1, 1000)
		changes[0] += 1
	if dev_b.local_is_new(1, 0, 1020):
		dev_b.note_local(1, 0, 1020)
		changes[1] += 1
	if dev_a.should_apply_remote(0, 1, 1060):   # B's bump reaches A
		changes[0] += 1
	if dev_b.should_apply_remote(1, 0, 1060):   # A's bump reaches B
		changes[1] += 1
	check(changes[0] == 1 and changes[1] == 1, "head-on bump counted once each side")

	# Only A sees it: B still gets pushed, then ignores its own late detection.
	var a2 := BumpBook.new()
	var b2 := BumpBook.new()
	check(a2.local_is_new(0, 1, 1000), "first local detection is new")
	a2.note_local(0, 1, 1000)
	check(b2.should_apply_remote(1, 0, 1040), "one-sided detection still moves the other car")
	check(not b2.local_is_new(1, 0, 1080), "late local detection after a received bump is skipped")
	check(not a2.local_is_new(0, 1, 1100), "same contact next frames is not new")
	check(a2.local_is_new(0, 1, 1400), "a new contact after the window counts again")
	check(b2.should_apply_remote(1, 0, 1400), "a received bump after the window applies")

	# The other car is seen reacting only after a delay, so the cars can look
	# overlapped for longer than the window: still the same contact.
	var g := BumpBook.new()
	g.note_local(0, 1, 1000)
	for t in [1100, 1200, 1300]:
		g.still_touching(0, 1, t)
	check(not g.local_is_new(0, 1, 1350), "a contact that keeps touching is not counted again")
	check(not g.should_apply_remote(0, 1, 1350), "nor is a late bump message for it")
	check(g.local_is_new(0, 1, 1460), "a new contact after they part counts")
	var h := BumpBook.new()
	h.still_touching(2, 3, 1000)
	check(h.local_is_new(2, 3, 1010), "touching with no counted contact doesn't block a new one")
	return true


func _session_bits() -> bool:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var re := RegEx.create_from_string("^[A-HJKMNP-Z]{4}$")
	var all_ok := true
	var seen := {}
	for i in 1000:
		var c := NetSession.make_code(rng)
		all_ok = all_ok and re.search(c) != null
		seen[c] = true
	check(all_ok, "room codes use only the 23 clear letters")
	check(seen.size() > 900, "room codes vary")
	var path := "user://net_check_settings.cfg"
	GameSettings.player_name = "  Asaf the Fast Racer "
	GameSettings.save_to(path)
	GameSettings.player_name = ""
	GameSettings.load_from(path)
	check(GameSettings.player_name == "Asaf the Fas", "name saved trimmed and capped at 12 (got '%s')" % GameSettings.player_name)
	var cfg := ConfigFile.new()
	cfg.set_value("settings", "player_name", 42)
	cfg.save(path)
	GameSettings.load_from(path)
	check(GameSettings.player_name == "", "a stored name of the wrong type is ignored")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return true


## Invite links: https://…/dirt-dash/?room=ABCD opens the join screen.
func _room_links() -> bool:
	var base := "https://agallea.github.io/dirt-dash/"
	check(RoomLink.make(base, "KPQX") == base + "?room=KPQX", "link = page + ?room=CODE (got %s)" % RoomLink.make(base, "KPQX"))
	check(RoomLink.make(base + "?room=AAAA#x", "KPQX") == base + "?room=KPQX", "an old query/hash on the page is dropped")
	check(RoomLink.code_from("?room=KPQX") == "KPQX", "reads the code")
	check(RoomLink.code_from("?room=kpqx") == "KPQX", "lower case is fine (keyboards autocorrect)")
	check(RoomLink.code_from("?utm=wa&room=KPQX&x=1") == "KPQX", "other parameters are ignored")
	check(RoomLink.code_from("?room=KPQ") == "" and RoomLink.code_from("?room=KIQX") == "" and RoomLink.code_from("") == "", "bad or missing codes give nothing")
	check(RoomLink.code_from("?room=KPQX%20") == "KPQX", "trailing junk from chat apps is trimmed")
	check("KPQX" in RoomLink.message("KPQX"), "share message names the room")
	return true
