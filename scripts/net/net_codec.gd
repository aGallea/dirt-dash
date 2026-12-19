class_name NetCodec
extends RefCounted
## Binary race messages, forwarded by the relay to everyone else in the room.
##   kind 1, car states: s32 race_ms (negative during the countdown), u8 count, then per car (34 bytes):
##     u8 id, f32 x y angle vx vy z vz, s8 throttle steer, u8 flags, s8 laps, u8 checkpoint
##   kind 2, bump: u8 target, u8 source, f32 impulse.x impulse.y spin, s32 race_ms
##   kind 3, item event: u8 event, u8 car, u8 a, u16 id, f32 x y angle, s32 race_ms
##     PICKUP: car took crate a. OIL: car dropped slick id at x,y.
##     ROCKET: car fired rocket id from x,y at angle, chasing car a (255 = none).
##     HIT: rocket or slick id hit car (a = 1 rocket, 2 slick, 3 blocked by a shield).
## Little-endian. Malformed input decodes to {}.

const KIND_STATES := 1
const KIND_BUMP := 2
const KIND_ITEM := 3
const CAR_BYTES := 34
const BUMP_BYTES := 19
const ITEM_BYTES := 22

const ITEM_PICKUP := 1
const ITEM_OIL := 2
const ITEM_ROCKET := 3
const ITEM_HIT := 4

const F_BOOSTING := 1
const F_AIRBORNE := 2
const F_FINISHED := 4
const F_ON_DECK := 8
const F_IN_TUNNEL := 16
const F_SHIELD := 32
const F_SPUN := 64


static func encode_states(race_ms: int, states: Array) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_u8(KIND_STATES)
	b.put_32(race_ms)
	b.put_u8(states.size())
	for s: Dictionary in states:
		b.put_u8(s["id"])
		var pos: Vector2 = s["pos"]
		var vel: Vector2 = s["vel"]
		for f in [pos.x, pos.y, s["angle"], vel.x, vel.y, s["z"], s["vz"]]:
			b.put_float(f)
		b.put_8(roundi(clampf(s["throttle"], -1.0, 1.0) * 127.0))
		b.put_8(roundi(clampf(s["steer"], -1.0, 1.0) * 127.0))
		var flags := 0
		flags |= F_BOOSTING if s["boosting"] else 0
		flags |= F_AIRBORNE if s["airborne"] else 0
		flags |= F_FINISHED if s["finished"] else 0
		flags |= F_ON_DECK if s["on_deck"] else 0
		flags |= F_IN_TUNNEL if s["in_tunnel"] else 0
		flags |= F_SHIELD if s.get("shield", false) else 0
		flags |= F_SPUN if s.get("spun", false) else 0
		b.put_u8(flags)
		b.put_8(clampi(s["laps"], -128, 127))
		b.put_u8(s["checkpoint"])
	return b.data_array


static func encode_bump(target: int, source: int, impulse: Vector2, spin: float, race_ms: int) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_u8(KIND_BUMP)
	b.put_u8(target)
	b.put_u8(source)
	b.put_float(impulse.x)
	b.put_float(impulse.y)
	b.put_float(spin)
	b.put_32(race_ms)
	return b.data_array


static func encode_item(event: int, car: int, a: int, id: int, pos: Vector2, angle: float, race_ms: int) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.put_u8(KIND_ITEM)
	b.put_u8(event)
	b.put_u8(car)
	b.put_u8(a)
	b.put_u16(id)
	b.put_float(pos.x)
	b.put_float(pos.y)
	b.put_float(angle)
	b.put_32(race_ms)
	return b.data_array


static func decode(bytes: PackedByteArray) -> Dictionary:
	if bytes.is_empty():
		return {}
	var b := StreamPeerBuffer.new()
	b.data_array = bytes
	match b.get_u8():
		KIND_STATES:
			if bytes.size() < 6:
				return {}
			var race_ms := b.get_32()
			var count := b.get_u8()
			if bytes.size() != 6 + count * CAR_BYTES:
				return {}
			var states: Array = []
			for i in count:
				var s := {"id": b.get_u8()}
				s["pos"] = Vector2(b.get_float(), b.get_float())
				s["angle"] = b.get_float()
				s["vel"] = Vector2(b.get_float(), b.get_float())
				s["z"] = b.get_float()
				s["vz"] = b.get_float()
				s["throttle"] = b.get_8() / 127.0
				s["steer"] = b.get_8() / 127.0
				var flags := b.get_u8()
				s["boosting"] = flags & F_BOOSTING != 0
				s["airborne"] = flags & F_AIRBORNE != 0
				s["finished"] = flags & F_FINISHED != 0
				s["on_deck"] = flags & F_ON_DECK != 0
				s["in_tunnel"] = flags & F_IN_TUNNEL != 0
				s["shield"] = flags & F_SHIELD != 0
				s["spun"] = flags & F_SPUN != 0
				s["laps"] = b.get_8()
				s["checkpoint"] = b.get_u8()
				states.append(s)
			return {"kind": "states", "race_ms": race_ms, "states": states}
		KIND_BUMP:
			if bytes.size() != BUMP_BYTES:
				return {}
			var d := {"kind": "bump", "target": b.get_u8(), "source": b.get_u8()}
			d["impulse"] = Vector2(b.get_float(), b.get_float())
			d["spin"] = b.get_float()
			d["race_ms"] = b.get_32()
			return d
		KIND_ITEM:
			if bytes.size() != ITEM_BYTES:
				return {}
			var e := {"kind": "item", "event": b.get_u8(), "car": b.get_u8(), "a": b.get_u8(), "id": b.get_u16()}
			e["pos"] = Vector2(b.get_float(), b.get_float())
			e["angle"] = b.get_float()
			e["race_ms"] = b.get_32()
			return e
	return {}


## What this device sends about a car it simulates.
static func car_state(car: Car) -> Dictionary:
	return {
		"id": car.car_index, "pos": car.global_position, "angle": car.rotation,
		"vel": car.velocity, "z": car.z, "vz": car.vz,
		"throttle": car.in_throttle, "steer": car.in_steer,
		"boosting": car.is_boosting(), "airborne": car.airborne, "finished": car.finished,
		"on_deck": car.on_deck, "in_tunnel": car.in_tunnel,
		"shield": car.shield_time > 0.0, "spun": car.spun_time > 0.0,
		"laps": car.laps_completed, "checkpoint": car.next_checkpoint,
	}


## Copies the non-pose parts of a received state onto a remote car (pose comes
## from SnapshotBuffer so it can be smoothed).
static func apply_visuals(car: Car, s: Dictionary) -> void:
	car.in_throttle = s["throttle"]
	car.in_steer = s["steer"]
	car.nitro_time = car.nitro_duration * 0.5 if s["boosting"] else 0.0
	car.airborne = s["airborne"]
	car.finished = s["finished"]
	car.on_deck = s["on_deck"]
	car.in_tunnel = s["in_tunnel"]
	car.shield_time = ItemRules.SHIELD_TIME if s.get("shield", false) else 0.0
	car.spun_time = ItemRules.SPIN_TIME * 0.5 if s.get("spun", false) else 0.0
	car.laps_completed = s["laps"]
	car.next_checkpoint = s["checkpoint"]
