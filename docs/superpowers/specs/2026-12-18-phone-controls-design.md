# Phone controls — design

Date: 2026-12-18 · Status: draft, awaiting approval

## Intent

Make Dirt Dash playable in a phone browser (the GitHub Pages build), as the
first step toward online races between friends on their own devices. Online
multiplayer is a separate, later project; weapons (missiles, mines, gun, …)
come after that. Both shape this design but are not built here.

## Goals

- Race with touch on a phone held in landscape: **steering control on the
  left, gas and nitro on the right**.
- Two steering controls, chosen in the menu (**Controls: WHEEL / STICK**),
  **wheel by default**.
- Fullscreen on phones where the browser allows it; installable to the home
  screen (fullscreen, landscape) where it doesn't (iPhone).
- Menus and results usable by tap on a small screen.
- Desktop/keyboard play looks and works as today.

## Non-goals

- Online multiplayer, weapons, tilt steering, native Android/iOS apps.
- Two players on one phone (touch mode is 1P; PLAY 2P stays keyboard-only).

## Anti-goals

- Controls covering the track on a normal phone.
- Touch steering that feels laggy or needs precise thumb placement.
- A layout that has to be reshuffled when weapons arrive.

## Approaches considered

- **A. Controls drawn in-game, window widened into the side strips — chosen.**
  The game keeps its 1280×720 world centred; the window grows sideways into
  the area that is black letterbox today, and the controls live there.
  Works in every build, multi-touch for free, retro look matches the game.
  Costs small fixes where code assumes a 1280-wide screen.
- B. HTML/JS buttons around the canvas: web-only, input plumbing across the
  JS bridge, doesn't look like the game.
- C. Controls on top of the 16:9 picture: simplest, but covers track corners
  on every phone and wastes the side strips.

## Design

### Screen and scaling
- `window/stretch/aspect` → `expand` (mode stays `canvas_items`, base
  1280×720). On a ~19.5:9 phone this adds roughly 200 px of strip on each
  side. The race camera keeps the track centred; the strips get a dark
  backdrop panel.
- Code that assumes exactly 1280×720 (menu centring, HUD badge row, finish
  screen) centres on the actual visible rect instead.
- Squarer screens (iPad, 4:3) have no strips: controls overlay the track
  edges there. Accepted.
- Portrait: a full-screen "rotate your phone" overlay. There is no pause
  system and none is added: a race keeps running behind the overlay.

### Touch mode
- Turns on at the first touch event and stays on for the session; nothing
  changes for mouse/keyboard players. Laptops with touchscreens work too.
- Touch drives player 1 only.

### Layout (landscape)

```
┌──────┬──────────────────────────────────┬──────┐
│ ◄ 🔊 │                                  │      │
│      │                                  │ [⚡]  │  nitro
│      │          track (unchanged)       │ [★]  │  reserved: fire (hidden for now)
│ (⊙)  │                                  │[BRK] │  brake / reverse
│wheel │                                  │[GAS] │  big, under the thumb
└──────┴──────────────────────────────────┴──────┘
```

- Left: the wheel or the stick, centred under the left thumb.
- Right: GAS (largest), BRAKE/REVERSE, NITRO, and an empty slot reserved
  for a future fire/weapon button so weapons don't force a new layout.
- Top-left: ◄ back to menu (replaces Esc) and 🔊 mute (replaces M).
- Each control tracks its own finger (multi-touch): steering and gas at
  once, nitro with the gas thumb.

### Wheel (default)
- Dragging around the wheel rotates it; the angle swept from where the
  finger landed sets steering, ±~120° = full lock, analog in between.
- Springs back to centre on release. Steers like the keys (relative to the
  car), so it reuses the car's existing `in_steer` unchanged.

### Stick
- "Point where you want to go": the car turns toward the stick's on-screen
  direction, whatever way it faces. Converted each tick to `in_steer` from
  the angle between car heading and stick direction (with a small dead zone
  and a gain tuned so it doesn't oscillate). Gas stays on its button.

### Input plumbing
- A new touch driver fills the same `in_throttle`, `in_steer`, `in_nitro`
  fields that `PlayerInput` fills from the keyboard; keyboard still works
  alongside touch (whichever is active wins per field).
- The car physics, AI and race code don't change.

### Menus
- Touch mode: bigger buttons, PLAY 2P hidden, help text describes touch
  controls, new **CONTROLS: WHEEL / STICK** row.
- The wheel/stick choice (and sound on/off) is saved between visits
  (`user://`, which is browser storage on the web).

### Fullscreen and install
- Android and other browsers that allow it: enter fullscreen on the first
  touch (browsers require it inside an input event; Godot docs confirm).
- iPhone: enable the web export's Progressive Web App option, display
  fullscreen, orientation landscape, with app icons (generated, matching
  the game's look). Menu shows a one-line "Add to Home Screen for
  fullscreen" hint on iPhone when not already installed.

### Testing
- Existing `--autotest` keeps passing; add a headless check that the wheel
  and stick map finger positions to the expected `in_steer` values.
- Manual: real phone(s) on the Pages build (Android Chrome, iPhone Safari,
  iPhone home-screen install) and desktop to confirm nothing changed.

## Left to the builder
- Exact sizes, colours and drawing of controls (match `UIStyle`).
- Wheel max angle, stick dead zone and gain, after trying them on a phone.
- Icon artwork for the installed app.

## Open
- Godot version: the project and CI use 4.5; 4.8 is out. Whether to upgrade
  first is decided before building (see conversation).
