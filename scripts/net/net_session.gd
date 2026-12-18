class_name NetSession
extends Node
## This device's connection to an online room on the relay: lobby state,
## race messages, ping-based clock sync, and automatic reconnects.
## Protocol: see docs/superpowers/plans/2026-12-18-online-races.md.

signal lobby_changed(players: Array, host_pid: String, settings: Dictionary, phase: String)
signal refused(reason: String)
signal connection_failed()
signal race_started(start: Dictionary)
signal binary_received(bytes: PackedByteArray)
signal race_ended(finishes: Array)
signal player_dropped(pid: String)
signal host_changed(pid: String)
## We asked to take back place `old_pid` but the relay gave us a new one (we
## were away too long): any race we were in is no longer ours.
signal identity_lost(old_pid: String)

const CODE_LETTERS := "ABCDEFGHJKMNPQRSTUVWXYZ"
const RETRY_DELAYS_MS: Array[int] = [500, 1000, 2000]
const GIVE_UP_MS := 120000          ## Matches the relay's lobby grace.
const PING_BURST := 5
const PING_BURST_GAP_MS := 400
const PING_EVERY_MS := 10000
const CLOSE_WAIT_MS := 1000
const REFUSALS: Array[String] = ["version", "full", "no_room", "exists", "name"]

var protocol: int = GameConfig.NET_PROTOCOL
var server := ""
var code := ""
var pid := ""
var token := ""                ## Secret for taking our place back after a drop.
var my_name := ""
var players: Array = []
var host_pid := ""
var settings: Dictionary = {}
var phase := "lobby"
var clock := ClockSync.new()

var _ws: WebSocketPeer = null
var _create := false
var _welcomed := false       ## Joined this room at least once.
var _hello_sent := false
var _left := false
var _refused := false
var _exists_retries := 0
var _retry_n := 0
var _retry_at := -1
var _lost_since := -1
var _pings_left := 0
var _next_ping := 0
var _closing_since := -1
var _rng := RandomNumberGenerator.new()
var _queued: Array[Dictionary] = []   ## finish / end said while reconnecting


static func make_code(rng: RandomNumberGenerator) -> String:
	var s := ""
	for i in 4:
		s += CODE_LETTERS[rng.randi_range(0, CODE_LETTERS.length() - 1)]
	return s


func _ready() -> void:
	_rng.randomize()


## Creates a new room and returns its code (retries silently if it's taken).
func create_room(server_url: String, player_name: String) -> String:
	_reset(server_url, make_code(_rng), player_name)
	_create = true
	_open()
	return code


func join_room(server_url: String, room_code: String, player_name: String, known_pid: String = "",
		known_token: String = "") -> void:
	_reset(server_url, room_code.to_upper(), player_name)
	pid = known_pid
	token = known_token
	_welcomed = known_pid != ""
	_open()


func is_host() -> bool:
	return pid != "" and pid == host_pid


func is_connected_to_room() -> bool:
	return _ws != null and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN and _hello_sent and pid != ""


func server_now_ms() -> int:
	return clock.server_now_ms(Time.get_ticks_msec())


func send_settings(track: int, laps: int, fill: int) -> void:
	_send({"t": "settings", "track": track, "laps": laps, "fill": fill})


func send_start() -> void:
	_send({"t": "start"})


func send_finish(car: int, time: float) -> void:
	_send_or_queue({"t": "finish", "car": car, "time": time})


func send_end() -> void:
	_send_or_queue({"t": "end"})


## Finish and end must not be lost to a reconnect: hold them until we're back.
func _send_or_queue(d: Dictionary) -> void:
	if is_connected_to_room():
		_send(d)
	else:
		_queued.append(d)


func send_binary(bytes: PackedByteArray) -> void:
	if is_connected_to_room():
		_ws.send(bytes)


func leave() -> void:
	_send({"t": "leave"})
	_left = true
	if _ws:
		_ws.close()
	SessionStore.clear()
	code = ""


## Test hook: lose the connection as a phone switching apps would.
func _debug_drop() -> void:
	if _ws:
		_ws.close()


func _reset(server_url: String, room_code: String, player_name: String) -> void:
	server = server_url
	code = room_code
	my_name = player_name
	pid = ""
	token = ""
	_queued.clear()
	players = []
	host_pid = ""
	phase = "lobby"
	clock = ClockSync.new()
	_create = false
	_welcomed = false
	_left = false
	_refused = false
	_exists_retries = 0
	_retry_n = 0
	_retry_at = -1
	_lost_since = -1


func _open() -> void:
	_ws = WebSocketPeer.new()
	_hello_sent = false
	var url := "%s/room/%s%s" % [server, code, "?create=1" if _create else ""]
	if _ws.connect_to_url(url) != OK:
		_ws = null
		_on_closed()


func _send(d: Dictionary) -> void:
	if _ws and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(d))


func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if _ws == null:
		if _retry_at >= 0 and now >= _retry_at:
			_retry_at = -1
			_open()
		return
	_ws.poll()
	var ws := _ws
	var state := ws.get_ready_state()
	if state == WebSocketPeer.STATE_OPEN and not _hello_sent:
		var hello := {"t": "hello", "v": protocol, "name": my_name}
		if pid != "":
			hello["pid"] = pid
			hello["token"] = token
		ws.send_text(JSON.stringify(hello))
		_hello_sent = true
	# Read everything that arrived, even if the socket is closing: a refusal
	# comes just before the relay closes the connection.
	while ws == _ws and ws.get_available_packet_count() > 0:
		var pkt := ws.get_packet()
		if ws.was_string_packet():
			_on_text(pkt.get_string_from_utf8())
		else:
			binary_received.emit(pkt)
	if ws != _ws:
		return
	match state:
		WebSocketPeer.STATE_OPEN:
			_closing_since = -1
			_maybe_ping(now)
		WebSocketPeer.STATE_CLOSING:
			# Don't wait forever for the other side to confirm the close.
			if _closing_since < 0:
				_closing_since = now
			elif now - _closing_since > CLOSE_WAIT_MS:
				_drop_socket()
		WebSocketPeer.STATE_CLOSED:
			# The relay also puts a refusal's reason in the close message, in
			# case the refusal text itself didn't get through.
			var reason := ws.get_close_reason()
			if not _refused and reason in REFUSALS:
				_on_text(JSON.stringify({"t": "refused", "reason": reason}))
				if ws != _ws:
					return
			_drop_socket()


func _drop_socket() -> void:
	_ws = null
	_closing_since = -1
	_on_closed()


func _maybe_ping(now: int) -> void:
	if pid == "" or phase != "lobby" or now < _next_ping:
		return
	_send({"t": "ping", "c": now})
	if _pings_left > 0:
		_pings_left -= 1
		_next_ping = now + PING_BURST_GAP_MS
	else:
		_next_ping = now + PING_EVERY_MS


func _on_closed() -> void:
	if _left or _refused:
		return
	if not _welcomed:
		connection_failed.emit()
		return
	var now := Time.get_ticks_msec()
	if _lost_since < 0:
		_lost_since = now
	if now - _lost_since > GIVE_UP_MS:
		_welcomed = false
		connection_failed.emit()
		return
	_retry_at = now + RETRY_DELAYS_MS[mini(_retry_n, RETRY_DELAYS_MS.size() - 1)]
	_retry_n += 1


func _on_text(text: String) -> void:
	var m: Variant = JSON.parse_string(text)
	if not (m is Dictionary) or not (m.get("t") is String):
		return
	match m["t"]:
		"welcome":
			var asked := pid
			pid = str(m["pid"])
			token = str(m.get("token", ""))
			_welcomed = true
			_create = false
			_retry_n = 0
			_lost_since = -1
			_pings_left = PING_BURST
			_next_ping = 0
			SessionStore.save(code, pid, token)
			_take_lobby(m)
			if asked != "" and asked != pid:
				_queued.clear()   # they were for the place we lost
				identity_lost.emit(asked)
			for q in _queued:
				_send(q)
			_queued.clear()
		"lobby":
			_take_lobby(m)
		"refused":
			var reason: String = str(m.get("reason", ""))
			if reason == "exists" and _create and _exists_retries < 5:
				_exists_retries += 1
				code = make_code(_rng)
				if _ws:
					_ws.close()
				_ws = null
				_open()
				return
			_refused = true
			refused.emit(reason)
		"pong":
			clock.add_sample(int(m["c"]), int(m["s"]), Time.get_ticks_msec())
		"start":
			phase = "racing"
			race_started.emit(m)
		"ended":
			race_ended.emit(m.get("finishes", []))
		"dropped":
			player_dropped.emit(str(m["pid"]))
		"host":
			host_pid = str(m["pid"])
			host_changed.emit(host_pid)


func _take_lobby(m: Dictionary) -> void:
	players = m.get("players", [])
	host_pid = str(m.get("host", ""))
	settings = m.get("settings", {})
	phase = str(m.get("phase", "lobby"))
	lobby_changed.emit(players, host_pid, settings, phase)
