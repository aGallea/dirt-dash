class_name WebShell
extends RefCounted
## Browser-only helpers: fullscreen and "installed to home screen" detection.


## Browsers only allow this from inside an input event: call it while handling
## a touch. iPhone Safari has no page fullscreen (install to home screen instead).
static func request_fullscreen(node: Node) -> void:
	if not OS.has_feature("web") or is_ios():
		return
	var win := node.get_tree().root
	if win.mode != Window.MODE_FULLSCREEN:
		win.mode = Window.MODE_FULLSCREEN


## Phone or tablet browser: start in the touch layout before the first tap.
static func is_mobile() -> bool:
	return OS.has_feature("web_android") or OS.has_feature("web_ios") \
			or (OS.has_feature("web_macos") and DisplayServer.is_touchscreen_available())


## A tablet-sized touch screen (shorter side at least 600 CSS px).
static func is_tablet() -> bool:
	if not OS.has_feature("web"):
		return false
	return bool(JavaScriptBridge.eval("Math.min(screen.width, screen.height) >= 600 && navigator.maxTouchPoints > 0", true))


static func is_ios() -> bool:
	return OS.has_feature("web_ios")


## True when running as an installed web app (home screen), not in a browser tab.
static func is_standalone() -> bool:
	if not OS.has_feature("web"):
		return false
	return bool(JavaScriptBridge.eval(
		"matchMedia('(display-mode: fullscreen)').matches || matchMedia('(display-mode: standalone)').matches || navigator.standalone === true", true))


## Asks the browser to look for a newer deploy now. It otherwise only looks when
## the page is opened, so a game left open would never hear of one. A newer
## build installs in the background and Godot's pwa_update_available fires.
static func check_for_update() -> void:
	if not OS.has_feature("web"):
		return
	JavaScriptBridge.eval("navigator.serviceWorker && navigator.serviceWorker.getRegistration().then((r) => r && r.update()).catch(() => {})", true)
