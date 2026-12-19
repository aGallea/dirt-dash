class_name GameSettings
extends RefCounted
## Player preferences kept between visits (user:// is browser storage on the web).

const PATH := "user://settings.cfg"

## "stick" (point where to go) or "wheel": the touch steering control.
static var controls: String = "stick"
static var muted: bool = false
## Name shown in online rooms (1–12 characters; "" until the player sets one).
static var player_name: String = ""


static func load_from(path: String = PATH) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return
	# Saved as "steer": the older "controls" key held the old default (wheel).
	var c: Variant = cfg.get_value("settings", "steer", "stick")
	controls = c if c is String and c in ["wheel", "stick"] else "stick"
	muted = bool(cfg.get_value("settings", "muted", muted))
	var n: Variant = cfg.get_value("settings", "player_name", "")
	player_name = clean_name(n) if n is String else ""


static func save_to(path: String = PATH) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("settings", "steer", controls)
	cfg.set_value("settings", "muted", muted)
	cfg.set_value("settings", "player_name", clean_name(player_name))
	cfg.save(path)


## Same rule as the relay: trimmed, at most 12 characters.
static func clean_name(raw: String) -> String:
	return raw.strip_edges().left(12).strip_edges()
