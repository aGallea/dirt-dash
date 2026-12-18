class_name GameSettings
extends RefCounted
## Player preferences kept between visits (user:// is browser storage on the web).

const PATH := "user://settings.cfg"

## "wheel" or "stick": the touch steering control.
static var controls: String = "wheel"
static var muted: bool = false
## Name shown in online rooms (1–12 characters; "" until the player sets one).
static var player_name: String = ""


static func load_from(path: String = PATH) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return
	var c: String = cfg.get_value("settings", "controls", controls)
	controls = c if c in ["wheel", "stick"] else "wheel"
	muted = bool(cfg.get_value("settings", "muted", muted))
	var n: Variant = cfg.get_value("settings", "player_name", "")
	player_name = clean_name(n) if n is String else ""


static func save_to(path: String = PATH) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("settings", "controls", controls)
	cfg.set_value("settings", "muted", muted)
	cfg.set_value("settings", "player_name", clean_name(player_name))
	cfg.save(path)


## Same rule as the relay: trimmed, at most 12 characters.
static func clean_name(raw: String) -> String:
	return raw.strip_edges().left(12).strip_edges()
