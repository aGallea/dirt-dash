class_name GameConfig
extends RefCounted
## Shared constants: tracks, car liveries, race defaults.

const TRACKS: Array[String] = [
	"res://tracks/red_canyon.json",
	"res://tracks/switchback_ridge.json",
	"res://tracks/overpass_eight.json",
	"res://tracks/frostbite_pass.json",
	"res://tracks/desert_serpent.json",
	"res://tracks/lumberjack_loop.json",
	"res://tracks/glacier_gauntlet.json",
	"res://tracks/canyon_coaster.json",
]

const CAR_COLORS: Array[Color] = [
	Color("e23b3b"),  # Red
	Color("3a6fe2"),  # Blue
	Color("f2c21b"),  # Yellow
	Color("37b24d"),  # Green
	Color("ff7a00"),  # Orange
	Color("9b4de2"),  # Purple
	Color("2ec4d6"),  # Cyan
	Color("ff6fb5"),  # Pink
	Color("a6e22e"),  # Lime
	Color("1f2a6b"),  # Navy
]
const CAR_NAMES: Array[String] = ["Red", "Blue", "Yellow", "Green", "Orange", "Purple", "Cyan", "Pink", "Lime", "Navy"]
const MAX_CARS := 10            ## Online races; offline races use 4.
const NET_PROTOCOL := 2         ## Bump when online messages change; the server refuses other versions.
const ONLINE_SERVER_URL := "wss://dirt-dash-rooms.dirt-dash-rooms.workers.dev"   ## wss://… of the relay; empty hides ONLINE.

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
