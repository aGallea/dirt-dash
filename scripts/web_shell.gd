class_name WebShell
extends RefCounted
## Browser-only helpers: fullscreen and "installed to home screen" detection.


static func is_ios() -> bool:
	return OS.has_feature("web_ios")


## True when running as an installed web app (home screen), not in a browser tab.
static func is_standalone() -> bool:
	if not OS.has_feature("web"):
		return false
	return bool(JavaScriptBridge.eval(
		"matchMedia('(display-mode: fullscreen)').matches || matchMedia('(display-mode: standalone)').matches || navigator.standalone === true", true))
