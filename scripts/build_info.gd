class_name BuildInfo
## Which build this is. The deploy workflow overwrites this file before
## exporting: VERSION is the number of commits on main (it only goes up),
## COMMIT the short commit id. Local runs say "dev".

const VERSION := "dev"
const COMMIT := ""


## "v42 · 26d36aa", or "dev build" when run from the editor or a local export.
static func label() -> String:
	if VERSION == "dev":
		return "dev build"
	return "v%s · %s" % [VERSION, COMMIT] if COMMIT != "" else "v" + VERSION
