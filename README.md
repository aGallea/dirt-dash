# Dirt Dash

[![Play in browser](https://img.shields.io/badge/%E2%96%B6%20Play-in%20browser-d9772f?style=for-the-badge)](https://agallea.github.io/dirt-dash/)
[![Build & deploy](https://github.com/aGallea/dirt-dash/actions/workflows/deploy-web.yml/badge.svg)](https://github.com/aGallea/dirt-dash/actions/workflows/deploy-web.yml)

A single-screen, top-down retro dirt-track racer for **Godot 4.x**, written in GDScript. It's inspired by
top-down arcade off-road racers like *GeneRally* and *Super Off Road*. It uses no image or audio
files: the track, cars, particles and every sound are generated in code. (The only PNGs are the
home-screen icons, and a script draws those too.)

Tracks have **height**: hills and jump ramps launch the cars into the air. They also have
**bridges** that cross over the road below, **tunnels** through mountains, and **ice**.
Spinning **?** crates on every track give a random item: an **oil slick**, a homing **rocket**,
a **shield** or a **nitro refill**.

![Gameplay on Overpass Eight: the pack climbs onto the bridge, then hits the jumps](docs/gameplay.gif)

| Red Canyon | Switchback Ridge |
|---|---|
| ![Red Canyon](docs/race_red_canyon.png) | ![Switchback Ridge](docs/race_switchback.png) |
| **Overpass Eight** | **Frostbite Pass** |
| ![Overpass Eight](docs/race_overpass_eight.png) | ![Frostbite Pass](docs/race_frostbite_pass.png) |
| **Desert Serpent** | **Lumberjack Loop** |
| ![Desert Serpent](docs/race_desert_serpent.png) | ![Lumberjack Loop](docs/race_lumberjack_loop.png) |
| **Glacier Gauntlet** | **Canyon Coaster** |
| ![Glacier Gauntlet](docs/race_glacier_gauntlet.png) | ![Canyon Coaster](docs/race_canyon_coaster.png) |

| Menu | Results |
|---|---|
| ![menu](docs/menu.png) | ![results](docs/results.png) |

### Tracks

| Track | Theme | Features | Handling |
|---|---|---|---|
| **Red Canyon** | dirt | Fast sweepers, a canyon dip with a mud bog, two hills and a jump | standard |
| **Switchback Ridge** | dirt | Three stacked hairpins, a jump on the start straight, hills | standard |
| **Overpass Eight** | dirt | Figure-8: over a wooden bridge, then under it. Two jumps and rolling hills | standard |
| **Frostbite Pass** | snow | Packed snow, glare-ice corners, a tunnel through the mountain, a kicker jump | standard |
| **Desert Serpent** | desert | A sand snake: four long rows, three hairpins, dune jumps and loose sand | loose: less grip, slides longer |
| **Lumberjack Loop** | forest | A wide figure-8 with two log bridges: over the track twice, under it twice. A muddy creek | grippy |
| **Glacier Gauntlet** | snow | A long ice tunnel, three switchbacks past a frozen lake, a jump on the top straight | faster top speed |
| **Canyon Coaster** | sunset | Three jumps in a row, a rollercoaster climb and a deep hairpin | faster, quicker to accelerate |

The menu shows a small map of the track you pick, since the menu covers the race behind it.

## Play in your browser

**▶ https://agallea.github.io/dirt-dash/**. Click the game once so it gets keyboard focus and sound,
then press Enter to start.

**On a phone:** open the same link and hold the phone sideways. The first tap switches to fullscreen
(Android and most browsers). On an iPhone, Safari can't make a page fullscreen, so tap **Share → Add to
Home Screen** and launch Dirt Dash from the home screen instead: it opens fullscreen in landscape. The
installed game caches itself for offline play.

**Versions:** the bottom right of the menu shows which build you're running, e.g. `v23 · 26d36aa`
(the number of commits on `main` and the commit id). The game looks for a new version when it starts,
every few minutes and whenever you return to the menu. When one has downloaded, the menu shows
**NEW VERSION READY - TAP TO UPDATE**; it's also applied by itself when you come back to the menu
after a race, never in the middle of one.

The link works once GitHub Pages is turned on for the repo (see below). After that, every push to `main`
rebuilds and redeploys the game through `.github/workflows/deploy-web.yml`. That workflow also runs
the self-test, and each run attaches a downloadable `dirt-dash-web` build.

<details><summary>Turning on GitHub Pages (one-time)</summary>

1. **Settings → Pages → Build and deployment → Source: GitHub Actions.**
2. Pages on a **private** repo needs a paid GitHub plan (Pro/Team). On a free account, make the repo public
   (**Settings → General → Danger Zone → Change visibility**). Or host the build on itch.io instead (below).
3. **Actions → Build & deploy web version → Run workflow**, or push any commit.

**itch.io alternative (works with a private repo):** download the `dirt-dash-web` artifact from an Actions
run, zip the files inside it, and upload the zip to a new itch.io project as an HTML game. Set the viewport to
1280×720.
</details>

The web build is single-threaded (`variant/thread_support=false`), so it runs on any static host without
special COOP/COEP headers. To build it locally, install the Godot 4.8 export templates
(**Editor → Manage Export Templates**) and run:

```bash
godot --headless --path . --export-release "Web" build/web/index.html
cd build/web && python3 -m http.server 8000   # then open http://localhost:8000
```

## Online races

Race friends on other phones or computers, up to 10 cars.

1. One player taps **PLAY ONLINE**, types a name and taps **CREATE**. The lobby shows a 4-letter room
   code and **SHARE LINK**, which opens the phone's share menu (WhatsApp, Messages…) or, on a computer,
   copies an invite link like `…/dirt-dash/?room=ABCD`. Switching apps to share it is fine; you keep
   your place for 2 minutes.
2. The others open the link (it lands on the join screen with the code filled in) and tap **JOIN**,
   or tap **PLAY ONLINE** and type the code.
3. The host picks the track, laps and **computer drivers** (off, fill to 4, or fill to 8), then taps **START**.

Each device drives its own car and sees the others about a tenth of a second behind. Bumps push both cars.
The race ends 2.5 s after the last player finishes, or 30 s after the winner. If the host leaves, the next
player becomes host and takes over the computer drivers. A player who drops out has 5 s to come back.

The rooms run on a small Cloudflare Worker in `server/` (see `server/README.md`). On Cloudflare's free plan
that's roughly 3–4 hours of full 10-car racing per day, and much more with fewer players. Past the daily
limit, new rooms fail until midnight UTC.

## Running it

1. Install **Godot 4.8** (the project and CI use 4.8 stable); the standard build works and you don't need .NET.
2. In the Project Manager, click **Import**, pick `project.godot` in this folder, then **Import & Edit**.
3. Press **F5** (Play). The window is 1280×720 and resizes cleanly.

From the command line:

```bash
godot --path .                                   # play
godot --headless --path . --fixed-fps 60 -- --autotest   # self-test: AI races on every track + input check
godot --headless --path . -s res://scripts/dev/track_check.gd  # track geometry check
godot --headless --path . -s res://scripts/dev/touch_check.gd  # touch controls + steering check
godot --path . -- --touch                        # play with the phone layout on a desktop
```

### Recording gameplay footage

`--demo=<seconds>` plays an AI-driven race (`--track=<index>` picks the track) and exits. Combine it with
Godot's Movie Maker mode to render footage frame by frame. Then convert it to a GIF with ffmpeg:

```bash
godot --path . --write-movie race.avi --fixed-fps 30 -- --demo=13 --track=0
ffmpeg -ss 2.6 -t 9 -i race.avi -vf "fps=15,scale=800:-1:flags=lanczos,split[a][b];[a]palettegen=max_colors=96[p];[b][p]paletteuse" docs/gameplay.gif
```

Add `--audio-render=<file.wav>` to `--demo` to write the race's sound to a WAV instead of the speakers.
It works headless, which makes it handy for checking the synth after changes:

```bash
godot --headless --path . -- --demo=14 --track=0 --audio-render=/tmp/race.wav
```

## Controls

| | Drive | Nitro | Use item |
|---|---|---|---|
| **Player 1** | `W` `A` `S` `D` | `Left Shift` or `Space` | `E` |
| **Player 2** | Arrow keys | `Right Shift` or `Enter` | `/` or `Right Ctrl` |

Playing alone (1P or online), player 2's keys drive your car too.

* `S` / `↓` brakes, and reverses once you've stopped. Braking hard in a turn makes the rear end
  slide out.
* `M` mutes and unmutes. `Esc` takes you back to the menu.
* Menu: **Play 1P** (vs 3 CPU), **Play 2P** (vs 2 CPU), **Track** (cycles through the tracks),
  **Laps** (3/5/7/10, default 5) and **Sound**.
* Each car starts with 3 nitro pips and gets one back for every lap it completes.

### Items

Two rows of **?** crates sit on every track. Drive through one with empty hands to get an item (it
shows under your badge, and on the phone's **FIRE** button); a taken crate comes back after 5 s.
Leaders mostly get oil and shields, cars at the back mostly rockets and nitro.

| Item | What it does |
|---|---|
| **Oil slick** | Dropped behind you; stays 12 s. Any car that drives over it spins out for about a second (jumping over it is safe). |
| **Rocket** | Flies down the track and homes in on the nearest car ahead; a hit spins it out. It blows up on walls, or after 4 s. |
| **Shield** | A bubble for 6 s that blocks one rocket or oil slick. |
| **Nitro refill** | Fills your nitro pips. |

Computer drivers use items too. Online, everyone sees the same crates, slicks and rockets; each
device decides the hits on its own car.

### Touch (phones and tablets)

On a phone the game opens in the touch layout (and switches to it on any device at the first touch):

* **Left thumb: steering.** Choose it in the menu with **Controls**:
  * **Stick** (default): put your thumb down anywhere on the left side and push toward where you
    want to go on screen (up = up the screen); the car turns to face that way. The stick centres
    where your thumb lands and follows it if you push past its edge, so there is no middle to find.
  * **Wheel**: slide your thumb left / right from where it lands. It steers like the keyboard
    (relative to the car) and straightens when you let go.
* **Right thumb:** four buttons in a cross, like a gamepad: **GAS** at the bottom, **BRAKE** on the
  left (hold to reverse), **NITRO** on the right and **FIRE** on top (uses the item it shows). Steer and accelerate at the same
  time; a thumb that slides off a button keeps it pressed until you lift it.
* Top left: **◀** back to the menu, and the speaker button to mute.
* Touch play is single-player (Play 2P is hidden on phones). The Controls and Sound choices are saved
  between visits.
* Hold the phone sideways; in portrait the game asks you to rotate it.

## Tuning the drift feel

Open `scenes/Car.tscn` and select the root node. Every handling value is an `@export` in the
Inspector, grouped by section (the defaults are in `scripts/car.gd`):

| Export | Default | What it does |
|---|---|---|
| `acceleration` | 330 | Forward thrust (px/s²) |
| `max_speed` | 265 | Top speed on packed dirt (px/s) |
| `reverse_speed` | 110 | Top speed in reverse |
| `brake_force` | 560 | How hard the brakes slow the car |
| `steer_speed` | 3.3 | Yaw rate at full lock (rad/s). Higher means a twitchier car |
| **`grip_factor`** | 9.0 | Sideways friction while the tyres grip. **Higher = on rails, lower = loose** |
| **`drift_factor`** | 2.4 | Sideways friction once the car breaks loose. **Lower = longer, lazier slides** |
| **`drift_threshold`** | 55 | Sideways speed at which the tyres let go. Lower means you drift more easily |
| `drift_steer_bonus` | 1.18 | Extra steering while sliding, so you can hold a drift |
| `brake_slide_grip` | 0.55 | Grip multiplier when braking hard into a turn |
| `nitro_boost_multiplier` | 1.45 | Top speed and thrust multiplier during a boost |
| `nitro_duration` | 1.4 | Length of each boost (s) |
| `nitro_max_pips` / `nitro_recharge_per_lap` | 3 / 1 | Boost economy |
| `mud_drag_multiplier` | 3.2 | Drag in mud. Sand uses 60% of the extra drag |
| `offtrack_drag_multiplier` | 2.2 | Drag on the rough verge between the dirt and the barrier |
| `wall_restitution` / `wall_friction` | 0.55 / 0.82 | How bouncy the barriers are, and how much speed you keep along them |
| `gravity` | 520 | Pull while airborne. Lower = longer, floatier jumps |
| `slope_pull` | 260 | How much hills slow you going up and speed you up going down |
| `air_steer` | 0.35 | Share of steering you keep in the air |
| `launch_tolerance` | 14 | Higher = cars stay glued to small bumps instead of hopping |

Recipes:

* **Big, floaty GeneRally slides:** `drift_factor` 1.5, `drift_threshold` 40.
* **Grippy kart feel:** `grip_factor` 14, `drift_threshold` 80.

The AI reads `max_speed` from each car, so its pace follows your changes. Each car's surface
grip and speed multipliers are in `SURF_GRIP` and `SURF_TOP` at the top of `car.gd`. Ice grips at
0.2 and packed snow at 0.78, against 1.0 for dirt. On the race
manager (`scenes/Race.tscn`) you can set `total_laps` and `hard_hit_speed`, the impact speed that
triggers hitstop and camera shake.

### How the physics works

Every tick the car's velocity is split into a **forward** and a **lateral** component. Throttle,
brakes and drag act on the forward part. The lateral part decays exponentially at
`grip_factor`, or at `drift_factor` once it goes past `drift_threshold`, with hysteresis. Steering
rotates the car body but not the velocity, so a hard turn at speed creates sideways velocity
that bleeds off slowly. That's the drift.

**Height (pseudo-3D).** Each track stores a ground height for every point along its centerline.
A grounded car follows that height. When the ground drops away faster than gravity could pull the
car down, for example at a ramp lip or a hill crest taken fast, the car launches. In the air it
keeps its momentum, has little steering and no grip, and lands with dust, a thud and screen
shake. Higher cars are drawn bigger, with their shadow further away.

**Bridges and tunnels.** A car always reads the height of the part of the track it's on, by
searching along the centerline near its last position. That's how a bridge deck can cross the
road below it. The deck and tunnel roofs are a separate overlay layer: cars on a deck are drawn
above it, and cars underneath are drawn below it. Cars hidden in a tunnel or under a bridge show
as a ring in their colour. Cars at different heights don't collide.

## Project layout

```
project.godot            1280x720 (stretches sideways on wider screens), Compatibility renderer, autoload "Sfx"
scenes/  Main.tscn       game flow root (scripts/main.gd)
         Race.tscn       race manager (scripts/race.gd)
         Car.tscn        car: the place to tune handling exports
scripts/ main.gd         menu (with an attract-mode race behind it) -> race -> results, plus test modes
         race.gd         simulation order, walls, car contacts, checkpoints/laps, standings,
                         3-2-1-GO countdown, hitstop, camera shake, particle bursts
         car.gd          arcade drift physics, procedural car drawing, dust/flame particles
         ai_driver.gd    look-ahead steering, corner braking, line offset, avoidance, nitro, unstuck
         player_input.gd keyboard (+ touch for player 1) -> car inputs
         touch_steer.gd  wheel / stick -> steering value
         game_settings.gd  saved settings (controls, sound)
         web_shell.gd    browser helpers: fullscreen, phone / installed-app detection
         input_setup.gd  InputMap for both players (left/right Shift are told apart)
         track_data.gd   loads tracks/*.json, Catmull-Rom spline, projection/surface/lap queries
         track_renderer.gd  static procedural track art in two layers: ground (surface, hill shading,
                         ramps, mud/sand/ice, curbs, barriers) and overlay (bridge decks, tunnel roofs)
         skid_layer.gd   persistent skid marks in a SubViewport that is never cleared
         audio_synth.gd  sound: recorded engines (geared pitch), skid and impacts; synthesized beeps,
                         chimes, whoosh and oil splat
         items/          item_icons.gd (drawn item art), item_rules.gd (odds, crate spots, rocket
                         flight), item_world.gd (crates, oil slicks, rockets in a race)
         net/            online: net_session.gd (room connection), race_link.gd (race <-> session),
                         net_codec.gd (binary messages), clock_sync.gd, snapshot_buffer.gd, bump_book.gd
         game_config.gd  track list, car colours, lap options
         ui/             hud.gd, main_menu.gd, track_thumb.gd (menu track map), finish_screen.gd, ui_style.gd,
                         touch_controls.gd (on-screen wheel/stick + buttons), rotate_overlay.gd
         dev/track_check.gd  geometry validator
         dev/track_preview.gd  renders one track to a PNG with its numbers (for designing tracks)
         dev/touch_check.gd  touch controls, steering, settings and menu checks
         dev/make_icons.gd   draws icons/ (home-screen and window icons)
         dev/audio_check.gd  sound checks
         dev/net_check.gd    online messages, clock and smoothing checks
         dev/items_check.gd  item rules, crate spots, rocket flight, item messages
         dev/online_check.gd game clients racing through a relay (see server/README.md)
assets/audio/            engine, skid and impact recordings (CC0, credits in its README)
server/                  online rooms relay (Cloudflare Worker + Durable Object)
icons/   icon_144.png, icon_180.png, icon_512.png (generated)
tracks/  red_canyon.json, switchback_ridge.json, overpass_eight.json, frostbite_pass.json,
         desert_serpent.json, lumberjack_loop.json, glacier_gauntlet.json, canyon_coaster.json
```

## Adding a track

Copy a JSON file in `tracks/` and add its path to `GameConfig.TRACKS`. The fields are:

* `points`: closed-loop control points in screen pixels, listed in driving order. Point 0 is the
  start/finish line, so put it on a straight.
* `half_width` and `verge_width`.
* `theme`: the look: `"dirt"`, `"snow"`, `"desert"`, `"forest"` or `"sunset"` (colours and
  roadside decorations). `surface`: `"dirt"` or `"snow"` (grip of the driving line).
* `physics` (optional): handling for this track, as multipliers of the car's normal values
  (1.0 = unchanged, each clamped to 0.5..1.5). Keys: `grip`, `drift` (sideways friction while
  sliding: lower means longer slides), `top_speed`, `accel`, `drag` and `steer`. Missing keys stay 1.0. Every car on the
  track, human or AI, gets the same handling:

```json
"physics": {"grip": 0.85, "drift": 0.85, "top_speed": 0.97}
```

* `patches`: circles of `"mud"`, `"sand"` or `"ice"`.
* `elevation`: a list of features. Each is anchored to a control point index (`at`, or
  `from`/`to`), with an optional `offset` / `offset_to` in pixels along the track:

```json
"elevation": [
  {"type": "hill",   "at": 3, "len": 200, "h": 26},
  {"type": "ramp",   "at": 9, "len": 80,  "h": 30},
  {"type": "bridge", "from": 6, "offset": -70, "to": 6, "offset_to": 70, "h": 44, "ramp": 100},
  {"type": "tunnel", "from": 6, "offset": 20, "to": 9, "offset_to": -10}
]
```

* `hill`: a smooth bump `len` px long and `h` px high.
* `ramp`: a straight kicker `len` px long rising to a lip of height `h` at the anchor. It's what
  launches cars.
* `bridge`: raises the road to `h` between the two anchors, with `ramp`-length approaches. It
  may cross over another part of the loop, and the barriers narrow onto the deck.
* `tunnel`: covers the road between the anchors with a mountain.

To see a track while you design it, render it to a picture (needs a display):
`godot --path . --resolution 1280x720 -s res://scripts/dev/track_preview.gd -- tracks/my_track.json out.png`.
It also prints the lap length, the tightest corner and the closest approach, with where they are.

Then run `scripts/dev/track_check.gd`. It checks that no corner is tighter than the barrier
offset and that separate parts of the loop aren't too close together. Bridges are allowed to
cross the road below them. Checkpoints (8 sectors)
and grid slots are generated automatically. A lap only counts once a car has passed every
sector in order.

## Notes

* Web builds play every sound as a browser sample (Web Audio, Godot's default on the web).
  Mixing in Godot on the game thread crackled on phones whenever a frame ran late, so the game
  uses no audio effects or live generators: the synthesized beeps, chimes and whooshes are
  rendered into clips once, and the engine recording is pre-filtered.
* If you export the game, add `*.json` to the export filter so the tracks are included.
