class_name RoomLink
extends RefCounted
## Invite links for online rooms: <game page>?room=CODE. Opening one lands on
## the join screen with the code filled in; the lobby's SHARE LINK sends one
## through the phone's share sheet (WhatsApp, Messages…) or copies it.

## Where the game lives, for links made outside a browser (desktop builds).
const PUBLIC_PAGE := "https://agallea.github.io/dirt-dash/"

static var _share_cb: JavaScriptObject   # kept alive until the browser answers


static func make(page: String, code: String) -> String:
	var base := page.get_slice("#", 0).get_slice("?", 0)
	return base + "?room=" + code


## The room code in a page's query string ("?room=k7qx&…"), or "" if none.
static func code_from(query: String) -> String:
	for part in query.trim_prefix("?").split("&"):
		if part.begins_with("room="):
			var raw := part.substr(5).uri_decode().strip_edges().to_upper()
			if raw.length() != 4:
				return ""
			for ch in raw:
				if not ch in NetSession.CODE_LETTERS:
					return ""
			return raw
	return ""


static func message(code: String) -> String:
	return "Race me in Dirt Dash! Room %s:" % code


## This page's address without its query (the browser's, or the public one).
static func page() -> String:
	if OS.has_feature("web"):
		return str(JavaScriptBridge.eval("location.origin + location.pathname", true))
	return PUBLIC_PAGE


## The page's query string ("" off the web).
static func page_query() -> String:
	if OS.has_feature("web"):
		return str(JavaScriptBridge.eval("location.search", true))
	return ""


## Drops ?room= from the address bar, so a reload doesn't join again.
static func clear_query() -> void:
	if OS.has_feature("web"):
		JavaScriptBridge.eval("history.replaceState(null, '', location.pathname + location.hash)", true)


## Shares `url`: the share sheet where there is one, else the clipboard.
## `done` gets "shared", "copied", "cancelled" or "show" (couldn't do either:
## the link is on screen to copy by hand).
static func share(url: String, text: String, done: Callable) -> void:
	if not OS.has_feature("web"):
		DisplayServer.clipboard_set(url)
		done.call("copied")
		return
	JavaScriptBridge.eval("""
window.ddShare = window.ddShare || function(url, text, done) {
	function copy() {
		if (navigator.clipboard && navigator.clipboard.writeText)
			navigator.clipboard.writeText(url).then(function() { done('copied'); }, function() { done('show'); });
		else done('show');
	}
	if (navigator.share)
		navigator.share({title: 'Dirt Dash', text: text, url: url}).then(
			function() { done('shared'); },
			function(e) { if (e && e.name === 'AbortError') done('cancelled'); else copy(); });
	else copy();
};""", true)
	_share_cb = JavaScriptBridge.create_callback(func(args: Array) -> void:
		done.call(str(args[0]) if args.size() > 0 else "show"))
	JavaScriptBridge.get_interface("window").ddShare(url, text, _share_cb)
