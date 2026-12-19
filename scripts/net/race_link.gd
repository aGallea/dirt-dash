class_name RaceLink
extends RefCounted
## Connects an online Race to its NetSession: our cars' states, bumps and
## finishes go out; other devices' states and bumps, and players leaving,
## come in. unlink() before the race is freed.

var net: NetSession
var race: Race
var send_enabled := true   ## Test hook: false acts like a frozen device.


func _init(session: NetSession, r: Race) -> void:
	net = session
	race = r
	race.states_out.connect(_send)
	race.bump_out.connect(_send)
	race.item_out.connect(_send)
	race.finish_out.connect(net.send_finish)
	race.end_out.connect(net.send_end)
	net.binary_received.connect(race.receive)
	net.player_dropped.connect(race.on_dropped)
	net.host_changed.connect(_on_host_changed)


func _on_host_changed(_pid: String) -> void:
	race.set_owner_ai(net.is_host())


func _send(bytes: PackedByteArray) -> void:
	if send_enabled:
		net.send_binary(bytes)


func unlink() -> void:
	if net.binary_received.is_connected(race.receive):
		net.binary_received.disconnect(race.receive)
	if net.player_dropped.is_connected(race.on_dropped):
		net.player_dropped.disconnect(race.on_dropped)
	if net.host_changed.is_connected(_on_host_changed):
		net.host_changed.disconnect(_on_host_changed)
