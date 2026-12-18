class_name ClockSync
extends RefCounted
## Estimates the relay's clock from ping/pong round trips, so every device can
## agree on when a race starts. The sample with the shortest round trip wins:
## its "server time = halfway through the trip" guess has the least error.

const KEEP := 8

var _samples: Array[Vector2i] = []   ## (rtt, offset)


func add_sample(client_send_ms: int, server_ms: int, client_recv_ms: int) -> void:
	var rtt := client_recv_ms - client_send_ms
	if rtt < 0:
		return
	_samples.append(Vector2i(rtt, server_ms - (client_send_ms + rtt / 2)))
	if _samples.size() > KEEP:
		_samples.remove_at(0)


func has_samples() -> bool:
	return not _samples.is_empty()


func _best() -> Vector2i:
	var best := Vector2i(1 << 30, 0)
	for s in _samples:
		if s.x < best.x:
			best = s
	return best if not _samples.is_empty() else Vector2i.ZERO


func offset_ms() -> int:
	return _best().y


func rtt_ms() -> int:
	return _best().x


func server_now_ms(client_now_ms: int) -> int:
	return client_now_ms + offset_ms()
