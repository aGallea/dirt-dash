class_name BumpBook
extends RefCounted
## Makes each online car-to-car contact change each car's speed exactly once.
## A contact may be seen here (local) and/or arrive as a bump message from the
## other car's device; whichever comes first counts, the other is skipped.

const WINDOW_MS := 150

var _last: Dictionary = {}   ## pair key -> race ms of the counted event


static func _key(a: int, b: int) -> int:
	return mini(a, b) * 64 + maxi(a, b)


func _recent(a: int, b: int, race_ms: int) -> bool:
	var k := _key(a, b)
	return _last.has(k) and race_ms - int(_last[k]) < WINDOW_MS


## A hit between our car a and car b seen here, and counted.
func note_local(a: int, b: int, race_ms: int) -> void:
	_last[_key(a, b)] = race_ms


## Whether a contact seen here is new (not already counted from either side).
func local_is_new(a: int, b: int, race_ms: int) -> bool:
	return not _recent(a, b, race_ms)


## The cars still overlap here: an already-counted contact stays the same
## contact until they part (the other car is seen reacting only after a delay).
func still_touching(a: int, b: int, race_ms: int) -> void:
	if _recent(a, b, race_ms):
		_last[_key(a, b)] = race_ms


## Whether a received bump on our car target from source should be applied.
## `race_ms` is the bump's own time stamp (when the other device saw the
## contact), so a slow connection can't make an old contact look new. If it
## applies it is counted at `now` (arrival), so our own sighting of the same
## contact right after is skipped.
func should_apply_remote(target: int, source: int, race_ms: int, now: int = -1) -> bool:
	if _recent(target, source, race_ms):
		return false
	_last[_key(target, source)] = maxi(race_ms, now)
	return true
