class_name SessionStore
extends RefCounted
## Remembers the room code, player id and rejoin token for this browser tab (sessionStorage),
## so a page reload can rejoin the lobby in the same place. Off the web it is
## kept in memory only.

const KEY := "dirtdash_room"

static var _mem: Dictionary = {}


static func save(code: String, pid: String, token: String = "") -> void:
	var d := {"code": code, "pid": pid, "token": token}
	if OS.has_feature("web"):
		JavaScriptBridge.eval("sessionStorage.setItem('%s', %s)" % [KEY, JSON.stringify(JSON.stringify(d))])
	else:
		_mem = d


static func load() -> Dictionary:
	var raw := ""
	if OS.has_feature("web"):
		var v: Variant = JavaScriptBridge.eval("sessionStorage.getItem('%s') || ''" % KEY)
		raw = v if v is String else ""
	else:
		raw = JSON.stringify(_mem) if not _mem.is_empty() else ""
	if raw == "":
		return {}
	var d: Variant = JSON.parse_string(raw)
	if d is Dictionary and d.get("code") is String and d.get("pid") is String:
		if not (d.get("token") is String):
			d["token"] = ""
		return d
	return {}


static func clear() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("sessionStorage.removeItem('%s')" % KEY)
	_mem = {}
