class_name SnapshotBuffer
extends RefCounted
## Recent states of one remote car, for drawing it smoothly a little in the
## past (interpolation) and guessing where it is now (extrapolation).

const DELAY_MS := 100          ## Remote cars are drawn this far behind the newest data.
const MAX_EXTRAP_MS := 250     ## Past the newest state, move on for at most this long.
const MAX_LERP_GAP_MS := 400   ## Never slide across a longer gap: it may cut through walls.
const KEEP_MS := 1000

var _times: Array[int] = []
var _states: Array[Dictionary] = []


func push(race_ms: int, s: Dictionary) -> void:
	if not _times.is_empty() and race_ms <= _times[-1]:
		return
	_times.append(race_ms)
	_states.append(s)
	while _times.size() > 2 and _times[0] < race_ms - KEEP_MS:
		_times.remove_at(0)
		_states.remove_at(0)


func newest_ms() -> int:
	return _times[-1] if not _times.is_empty() else -1


func clear() -> void:
	_times.clear()
	_states.clear()


func is_stale(race_ms: float) -> bool:
	return _times.is_empty() or race_ms - _times[-1] > MAX_EXTRAP_MS


## Pose at race time t: pos, vel, angle, z, vz plus the other fields of the
## nearest state. {} when empty.
func sample(race_ms: float) -> Dictionary:
	if _times.is_empty():
		return {}
	if race_ms <= _times[0]:
		return _states[0].duplicate()
	for i in range(_times.size() - 1, -1, -1):
		if _times[i] <= race_ms:
			if i == _times.size() - 1:
				return _extrapolate(i, race_ms)
			var t0 := _times[i]
			var t1 := _times[i + 1]
			if t1 - t0 > MAX_LERP_GAP_MS:
				return _extrapolate(i, race_ms)
			return _lerp(_states[i], _states[i + 1], (race_ms - t0) / float(t1 - t0))
	return _states[0].duplicate()


## Best guess of where the car is right now (for collisions).
func extrapolated(race_ms: float) -> Dictionary:
	return sample(race_ms)


func _extrapolate(i: int, race_ms: float) -> Dictionary:
	var s: Dictionary = _states[i].duplicate()
	var dt := minf(race_ms - _times[i], MAX_EXTRAP_MS) / 1000.0
	s["pos"] = (s["pos"] as Vector2) + (s["vel"] as Vector2) * dt
	s["z"] = maxf(float(s["z"]) + float(s["vz"]) * dt, 0.0) if s["airborne"] else s["z"]
	return s


func _lerp(a: Dictionary, b: Dictionary, w: float) -> Dictionary:
	var s := b.duplicate()
	s["pos"] = (a["pos"] as Vector2).lerp(b["pos"], w)
	s["vel"] = (a["vel"] as Vector2).lerp(b["vel"], w)
	s["angle"] = lerp_angle(float(a["angle"]), float(b["angle"]), w)
	s["z"] = lerpf(a["z"], b["z"], w)
	s["vz"] = lerpf(a["vz"], b["vz"], w)
	return s
