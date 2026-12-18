class_name GameSettings
extends RefCounted
## Player preferences kept between visits (user:// is browser storage on the web).

const PATH := "user://settings.cfg"

## "wheel" or "stick": the touch steering control.
static var controls: String = "wheel"
static var muted: bool = false


static func load_from(path: String = PATH) -> void:
	var cfg := ConfigFile.new()
	if cfg.load(path) != OK:
		return
	var c: String = cfg.get_value("settings", "controls", controls)
	controls = c if c in ["wheel", "stick"] else "wheel"
	muted = bool(cfg.get_value("settings", "muted", muted))


static func save_to(path: String = PATH) -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("settings", "controls", controls)
	cfg.set_value("settings", "muted", muted)
	cfg.save(path)
