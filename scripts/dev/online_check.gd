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
	check(await _sessions(url) == true, "session section ran to the end")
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
