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
