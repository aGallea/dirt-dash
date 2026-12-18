# Phone Controls Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Upgrade to Godot 4.8, then make Dirt Dash playable in a phone browser with on-screen wheel/stick + gas/brake/nitro, fullscreen/installable, with keyboard play unchanged.

**Architecture:** The window stretches sideways (`aspect=expand`) so the 1280×720 world stays centred and touch controls live in the side strips. A `TouchControls` UI node owns multi-touch state; `PlayerInput` (P1) merges it with the keyboard into the car's existing `in_throttle / in_steer / in_nitro`. Steering math lives in pure static functions so it is testable headless. Car physics, AI and race logic don't change.

**Tech Stack:** Godot 4.8 (GDScript, Compatibility renderer, Web export), GitHub Actions → Pages.

**Spec:** `docs/superpowers/specs/2026-12-18-phone-controls-design.md`

## Global Constraints

- Godot **4.8** everywhere: `project.godot` features, CI `GODOT_VERSION`, local binary.
- Base viewport stays **1280×720**, stretch mode `canvas_items`, aspect `expand`.
- Touch mode turns on at the **first touch event** and stays on for the session; touch drives **player 1 only**.
- Default steering control: **wheel**. Menu row text: `CONTROLS:  WHEEL  ▸` / `CONTROLS:  STICK  ▸`.
- Wheel full lock at **±120°** swept; springs back to 0 on release.
- Desktop/keyboard: no visible change except layout centring on non-16:9 windows.
- No new image/audio assets except generated PWA icons.
- Existing checks must keep passing: `--autotest`, `scripts/dev/track_check.gd`.

## Review Focus

1. A thumb that slides off GAS (or off the wheel) while still touching must keep that control held until the finger lifts — tracked by touch index, not by hit-testing each drag. → test in Task 4.
2. App switch / tab hidden / focus lost while touching must release every control (no stuck gas). → test in Task 4.
3. Stick pointing straight behind the car (±180°) must not flip steering direction every tick. → test in Task 2.
4. Tapping menu buttons in touch mode must not also drive or trigger nitro; the first tap (which also requests fullscreen) must still press the button. → manual check in Task 7.
5. Touchscreen laptop: keyboard and touch both work in the same race. → test in Task 5.

## Local tools

- Godot 4.8 binary + web export templates in the session scratchpad (`$G` below = path to the Godot 4.8 binary).
- Headless checks: `$G --headless --path . --fixed-fps 60 -- --autotest` (expect `[autotest] RESULT: PASS`), `$G --headless --path . -s res://scripts/dev/track_check.gd`.
- Browser check: local web export served over HTTP, driven with Playwright in mobile emulation (touch + landscape).

---

### Task 1: Upgrade to Godot 4.8

**Files:**
- Modify: `project.godot` (`config/features`), `.github/workflows/*.yml` (`GODOT_VERSION: "4.8"`), any files the editor rewrites on import (`*.uid`, `export_presets.cfg`).

- [ ] **Step 1:** Download Godot 4.8 macOS binary and 4.8 export templates to the scratchpad; install templates to `~/Library/Application Support/Godot/export_templates/4.8.stable/` (web templates only).
- [ ] **Step 2:** `$G --headless --path . --import`; review `git diff` — keep only version-driven changes. Set `config/features` to `"4.8"`.
- [ ] **Step 3:** Run autotest → PASS; track_check → passes; `--demo=14 --audio-render=…` → WAV written, analyse with the audio scripts: no errors, levels within 1 dB of the 4.5 render.
- [ ] **Step 4:** Export web (`--export-release "Web" build/web/index.html`), serve locally, load in Playwright: no console errors, menu renders, a race starts with keyboard.
- [ ] **Step 5:** Set CI `GODOT_VERSION: "4.8"` (template archive name pattern unchanged: verify the 4.8 release asset names match the workflow's URLs).
- [ ] **Step 6:** Commit `Upgrade to Godot 4.8`.

### Task 2: Steering math

**Files:**
- Create: `scripts/touch_steer.gd` (`class_name TouchSteer`, static only)
- Create: `scripts/dev/touch_check.gd` (headless test runner, `extends SceneTree`, prints `[touch_check] PASS`/`FAIL`, exits 0/1)
- Modify: CI workflow — add step running touch_check after autotest.

**Interfaces:**
- Produces:
  - `TouchSteer.WHEEL_MAX := deg_to_rad(120.0)`
  - `static func wheel_steer(swept: float) -> float` — `clampf(swept / WHEEL_MAX, -1, 1)`; positive swept (clockwise on screen) = positive steer (turn right).
  - `static func stick_steer(stick: Vector2, heading: float, prev_steer: float = 0.0) -> float` — `stick` in -1..1 per axis (screen coords, y down), `heading` = car `rotation`. Returns 0 inside dead zone `0.25`; else `clampf(diff * 2.0, -1, 1)` with `diff = wrapf(stick.angle() - heading, -PI, PI)`; when `absf(diff) > PI - 0.35` keep the sign of `prev_steer` (if non-zero) at full lock.

- [ ] **Step 1: Write failing tests in `touch_check.gd`**

```gdscript
check(is_equal_approx(TouchSteer.wheel_steer(0.0), 0.0), "wheel centre")
check(is_equal_approx(TouchSteer.wheel_steer(deg_to_rad(60)), 0.5), "wheel half right")
check(is_equal_approx(TouchSteer.wheel_steer(deg_to_rad(-300)), -1.0), "wheel clamps")
check(TouchSteer.stick_steer(Vector2(0.1, 0.1), 0.0) == 0.0, "stick dead zone")
check(is_equal_approx(TouchSteer.stick_steer(Vector2(1, 0), 0.0), 0.0), "stick ahead")
check(TouchSteer.stick_steer(Vector2(0, 1), 0.0) > 0.99, "stick screen-down from heading right = turn right")
check(TouchSteer.stick_steer(Vector2(0, -1), 0.0) < -0.99, "stick screen-up = turn left")
check(TouchSteer.stick_steer(Vector2(1, 0), PI / 2) < -0.99, "car facing down, stick right = turn left")
check(TouchSteer.stick_steer(Vector2(-1, 0.01), 0.0, -1.0) < -0.99, "behind: keeps previous side (left)")
check(TouchSteer.stick_steer(Vector2(-1, -0.01), 0.0, 1.0) > 0.99, "behind: keeps previous side (right)")
```

- [ ] **Step 2:** Run `$G --headless --path . -s res://scripts/dev/touch_check.gd` → FAIL (TouchSteer missing).
- [ ] **Step 3:** Implement `scripts/touch_steer.gd` per the interface.
- [ ] **Step 4:** Run → `[touch_check] PASS`.
- [ ] **Step 5:** Add CI step; commit `Touch steering math + headless check`.

### Task 3: Wider screen layout

**Files:**
- Modify: `project.godot` (`window/stretch/aspect="expand"`), `scripts/ui/main_menu.gd` (centring), `scripts/ui/finish_screen.gd` (centring), `scripts/ui/hud.gd` (badge row centre, help line), `scripts/main.gd` (dim overlay if sized to 1280×720).

**Interfaces:**
- Produces: `UIStyle.visible_rect(node: CanvasItem) -> Rect2` — the viewport's visible rect (`node.get_viewport_rect()`); all UI centring uses its centre instead of `Vector2(1280, 720)`.
- Race world: camera stays at (640, 360); world keeps 0..1280 × 0..720 coords.

- [ ] **Step 1:** Grep for `1280` / `720` in `scripts/ui` and `main.gd`; replace screen-size assumptions with `UIStyle.visible_rect`; recentre on `get_viewport().size_changed`.
- [ ] **Step 2:** Screenshot check with `--shot` at window sizes 1280×720 and 2340×1080 (`--resolution`): menu, HUD badges and results centred; track centred with equal strips; 1280×720 images match the old ones visually.
- [ ] **Step 3:** autotest PASS; commit `Stretch window sideways for phone control strips`.

### Task 4: TouchControls node

**Files:**
- Create: `scripts/ui/touch_controls.gd` (`class_name TouchControls extends Control`)
- Modify: `scripts/dev/touch_check.gd` (event tests)

**Interfaces:**
- Consumes: `TouchSteer.wheel_steer`, `UIStyle.visible_rect`.
- Produces:
  - `static var touch_mode: bool = false` — set true on the first `InputEventScreenTouch` anywhere (in `_input`, not consumed).
  - `var steer_mode: String = "wheel"` (`"wheel"` | `"stick"`)
  - Read-outs updated from events: `throttle: float` (GAS = +1, BRAKE = -1, both = 0), `wheel_swept: float` (radians, 0 when released), `stick: Vector2` (-1..1, zero when released), `nitro: bool`, `steering_held: bool`.
  - `func release_all() -> void` — clears every held control; called on `NOTIFICATION_APPLICATION_FOCUS_OUT`, `NOTIFICATION_WM_WINDOW_FOCUS_OUT` and when hidden.
  - Signals: `menu_pressed`, `mute_pressed`.
  - `func layout_rects() -> Dictionary` — `{"steer", "gas", "brake", "nitro", "fire", "menu", "mute"}` → `Rect2` in viewport coords, from the visible rect: steering circle centred in the left strip at 72% height, GAS largest at bottom of right strip, BRAKE left of/above GAS, NITRO top, `fire` reserved between NITRO and BRAKE (not drawn, not hit-tested). On screens with strips narrower than 150 px, controls overlay the track edges at the same positions.
- Ownership: each control remembers the touch `index` that pressed it; drags with that index update it even outside its rect; release of that index frees it. Wheel: swept accumulates `wrapf(angle_now - angle_prev, -PI, PI)` around the wheel centre from the landing point.
- Draws only when `touch_mode` and visible: dark strip backdrops, wheel (rotated by `wheel_swept`) or stick (base + knob), buttons (pressed state brighter), UIStyle colours.

- [ ] **Step 1: Write failing tests** (in `touch_check.gd`, instantiating TouchControls in a 2340×1080 root and feeding `_input` synthetic `InputEventScreenTouch` / `InputEventScreenDrag`):
  - touch inside `gas` → `throttle == 1.0`; drag same index far outside → still `1.0`; release → `0.0`. (Review Focus 1)
  - gas + brake held → `throttle == 0.0`.
  - wheel: press at top of wheel, drag a quarter circle clockwise → `wheel_swept ≈ PI/2`; release → `0.0`.
  - stick: press at centre, drag to right edge → `stick.x ≈ 1`; release → `Vector2.ZERO`.
  - gas held, `release_all()` → `throttle == 0.0`, `nitro == false`. (Review Focus 2)
  - first touch anywhere → `TouchControls.touch_mode == true`.
- [ ] **Step 2:** Run → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run → PASS; commit `TouchControls: wheel, stick, gas, brake, nitro`.

### Task 5: Settings + driving with touch

**Files:**
- Create: `scripts/game_settings.gd` (`class_name GameSettings`, static)
- Modify: `scripts/player_input.gd`, `scripts/race.gd:100` (pass touch controls to P1), `scripts/main.gd` (create TouchControls under the UI layer; ◄ → `show_menu()`, 🔊 → mute; hide during menu/results; apply `GameSettings` at start), `scripts/ui/hud.gd` (help line hidden in touch mode).

**Interfaces:**
- Produces:
  - `GameSettings.controls: String = "wheel"`, `GameSettings.muted: bool = false`, `static func load_from(path := "user://settings.cfg") -> void`, `static func save_to(path := "user://settings.cfg") -> void` (ConfigFile, section `"settings"`).
  - `PlayerInput.new(player_num: int, touch: TouchControls = null)`; `update()` for P1 with touch: `in_throttle = clampf(keys + touch.throttle, -1, 1)`; `in_steer` = keys if keys ≠ 0, else `TouchSteer.wheel_steer(touch.wheel_swept)` or `TouchSteer.stick_steer(touch.stick, car.rotation, car.in_steer)` by `touch.steer_mode`; `in_nitro = keys or touch.nitro`.
  - `Race.setup(..., touch: TouchControls = null)`.
- [ ] **Step 1: Failing tests** (touch_check): settings round-trip through a temp path; PlayerInput with a TouchControls holding GAS and keyboard `p1_left` pressed via `Input.action_press` → `in_throttle == 1`, `in_steer == -1` (Review Focus 5); keyboard released + wheel_swept = 60° → `in_steer ≈ 0.5`.
- [ ] **Step 2:** Run → FAIL. **Step 3:** Implement. **Step 4:** Run → PASS; autotest PASS.
- [ ] **Step 5:** Commit `Drive player 1 with touch controls; persist settings`.

### Task 6: Touch-friendly menus

**Files:**
- Modify: `scripts/ui/main_menu.gd`, `scripts/ui/finish_screen.gd`, `scripts/ui/ui_style.gd`.

**Interfaces:**
- Consumes: `TouchControls.touch_mode`, `GameSettings`.
- Produces: `MainMenu.apply_touch_mode()` (called by main.gd when touch mode turns on): PLAY 2P hidden; buttons min height 56 px and font +4; help text → `"Left thumb: steer  ·  Right thumb: GAS / BRAKE / NITRO\n◄ menu  ·  🔊 sound"`; CONTROLS row visible (also shown on desktop so it can be set ahead) cycling wheel ↔ stick, saving `GameSettings`; SOUND row also saves.
- iPhone hint row: `"iPhone: Share ▸ Add to Home Screen for fullscreen"`, shown only when `OS.has_feature("web_ios")` and not running as installed app (Task 7 provides `WebShell.is_standalone()`).

- [ ] **Step 1:** Implement; screenshot menu at 2340×1080 with touch mode forced on and at 1280×720 desktop.
- [ ] **Step 2:** autotest PASS; commit `Touch-friendly menus + CONTROLS option`.

### Task 7: Fullscreen, install, rotate prompt

**Files:**
- Create: `scripts/web_shell.gd` (`class_name WebShell`, static), `scripts/ui/rotate_overlay.gd`, `scripts/dev/make_icons.gd`, `icons/icon_144.png`, `icons/icon_180.png`, `icons/icon_512.png`
- Modify: `export_presets.cfg` (PWA enabled, display fullscreen, orientation landscape, icon paths, background colour = clear colour), `scripts/main.gd`, `README.md`.

**Interfaces:**
- Produces:
  - `WebShell.request_fullscreen() -> void` — only when `OS.has_feature("web")`, not iOS, and not already fullscreen: `get_tree().root.mode = Window.MODE_FULLSCREEN`. Must be called from inside the touch event handler (TouchControls `_input` on first touch).
  - `WebShell.is_standalone() -> bool` — web only, via `JavaScriptBridge.eval("matchMedia('(display-mode: fullscreen)').matches || matchMedia('(display-mode: standalone)').matches || navigator.standalone === true", true)`.
  - Rotate overlay: full-screen panel `"Rotate your phone ↻"` shown when touch mode and visible rect height > width.
  - `make_icons.gd` (`extends SceneTree`): draws the red car on the track-dirt colour into `Image`s and saves the three PNGs; run once, output committed.
- [ ] **Step 1:** Implement; verify feature tags (`web_ios`, `web_android`) against 4.8 docs before relying on them.
- [ ] **Step 2:** Web export succeeds with PWA on; Playwright mobile emulation (Pixel-class, landscape, touch): first tap enters fullscreen (or requests it), menu tap starts a race and does not drive (Review Focus 4), wheel + gas drive the car, ◄ returns to menu; portrait shows rotate overlay; manifest served with display `fullscreen`, orientation `landscape`.
- [ ] **Step 3:** README: phone section (touch controls, Add to Home Screen on iPhone), CONTROLS option, touch_check command; update help/controls table.
- [ ] **Step 4:** autotest + touch_check PASS; commit `Fullscreen, installable web app, rotate prompt`.

### Task 8: Finish

- [ ] Push branch, open PR to `main` with test plan incl. real-phone checklist (Android Chrome, iPhone Safari, iPhone home-screen install, desktop unchanged). Merge only on the user's say-so.
