class_name GameConfig
extends RefCounted
## Shared constants: tracks, car liveries, race defaults.

const TRACKS: Array[String] = [
	"res://tracks/red_canyon.json",
	"res://tracks/switchback_ridge.json",
	"res://tracks/overpass_eight.json",
	"res://tracks/frostbite_pass.json",
]

const CAR_COLORS: Array[Color] = [
	Color("e23b3b"),  # Red
	Color("3a6fe2"),  # Blue
	Color("f2c21b"),  # Yellow
	Color("37b24d"),  # Green
]
const CAR_NAMES: Array[String] = ["Red", "Blue", "Yellow", "Green"]

const DEFAULT_LAPS := 5
const LAP_OPTIONS: Array[int] = [3, 5, 7, 10]


static func ordinal(n: int) -> String:
	match n:
		1: return "1st"
		2: return "2nd"
		3: return "3rd"
	return "%dth" % n


static func format_time(t: float) -> String:
	if t < 0.0 or is_inf(t):
		return "--:--.--"
	var m := int(t / 60.0)
	var s := t - m * 60.0
	return "%d:%05.2f" % [m, s]
