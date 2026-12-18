class_name ClockSync
extends RefCounted
## Estimates the relay's clock from ping/pong round trips, so every device can
## agree on when a race starts. The sample with the shortest round trip wins:
## its "server time = halfway through the trip" guess has the least error.

const KEEP := 8

## [rtt, offset] pairs. Plain ints (64-bit): Vector2i would overflow on the
## relay's clock, which counts milliseconds since 1970.
var _samples: Array[Array] = []


func add_sample(client_send_ms: int, server_ms: int, client_recv_ms: int) -> void:
	var rtt := client_recv_ms - client_send_ms
	if rtt < 0:
		return
	_samples.append([rtt, server_ms - (client_send_ms + rtt / 2)])
	if _samples.size() > KEEP:
		_samples.remove_at(0)


func has_samples() -> bool:
	return not _samples.is_empty()


func _best() -> Array:
	if _samples.is_empty():
		return [0, 0]
	var best: Array = _samples[0]
	for s in _samples:
		if int(s[0]) < int(best[0]):
			best = s
	return best


func offset_ms() -> int:
	return int(_best()[1])


func rtt_ms() -> int:
	return int(_best()[0])


func server_now_ms(client_now_ms: int) -> int:
	return client_now_ms + offset_ms()
