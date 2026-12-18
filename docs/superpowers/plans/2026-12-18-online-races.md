# Online Races Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Friends race online from their own devices. Rooms are joined by a 4-letter code and hold up to 10 cars, with optional computer drivers and bumps that affect both cars.

**Architecture:**
- **Server:** a Cloudflare Worker plus one Durable Object per room (WebSocket Hibernation API). It keeps the lobby (players, host, settings, phase) and forwards binary race frames, and knows no physics.
- **Clients:** each Godot client simulates the cars it owns (its player car; the host also owns the computer cars). Other cars are drawn from interpolated snapshots. Bumps are detected locally against extrapolated remote positions and sent to the other car's owner, which skips duplicates.

**Tech Stack:**
- Godot 4.8 GDScript (web export, `WebSocketPeer`);
- Cloudflare Workers + Durable Objects (SQLite class, free plan), `wrangler`;
- Node 24 `node --test` with the global `WebSocket`, for server tests.

**Spec:** `docs/superpowers/specs/2026-12-18-online-races-design.md`

## Global Constraints

- **Limits:**
  - Max 10 cars per race and max 10 players per room.
  - Room code: 4 letters from `ABCDEFGHJKMNPQRSTUVWXYZ` (no O, I or L).
  - Names: 1–12 characters after trim. Duplicates get a number added by the server: `Dana`, `Dana2`, `Dana3`.
- **Computer-driver fill:** OFF / FILL TO 4 / FILL TO 8 (stored as `fill` 0/4/8). It only fills empty places.
- **Network rates and timings:**
  - State send rate: 15 Hz per device.
  - Remote cars are drawn 100 ms behind; extrapolation runs for at most 250 ms, then the car holds.
  - Bump de-duplication window: 150 ms.
- **Grace periods:**
  - lobby grace 120 s;
  - empty room kept 120 s;
  - race grace 5 s.
  - The server reads these from env vars `LOBBY_GRACE_MS`, `EMPTY_ROOM_MS` and `RACE_GRACE_MS`, so tests can shorten them.
- **Race end (online):** 2.5 s after every connected player has finished, OR 30 s after the first player finishes. The host decides.
- **Grid:** players in join order, then computer cars. Slot i = `track.grid_slot(i)`.
- **Protocol:** `GameConfig.NET_PROTOCOL := 1`. The server refuses a join whose version differs from the room's.
- **Online-only behaviour:**
  - `hitstop` is off; shake and sound stay.
  - No web-update reloads while in online mode.
  - Keyboard play online uses the player-1 keys.
- **Copy (exact):**
  - Server unreachable: "Can't reach online races — they may be full for today. Try again later." (This deliberately differs from the spec's wording: the browser can't tell the daily free limit apart from other connection failures, so the message covers both.)
  - "Update needed".
  - "Race in progress — you're in the next one".
- **Single-player, 2P keyboard, attract demo and phone touch** keep 4 cars and behave exactly as today. `--autotest`, `track_check` and `touch_check` must stay green.
- **Server:** Free plan only. The Durable Object class uses `new_sqlite_classes`.

## Review Focus

1. **Phone backgrounding in the lobby:** the host switches app for 30 s to share the code, then returns. They should still be host, and the code still valid.
2. **Host leaves mid-race with computer cars:** the next player takes over the computer cars, and every device keeps seeing them move.
3. **Two cars meet head-on at speed:** both cars react exactly once on both devices (no double impulse, no missed bump).
4. **A player's device freezes for 3 s mid-race** (tab hidden, no reload): their car resumes, and the others see it frozen and faded meanwhile, not teleporting through walls.
5. **A stale installed copy joins a room:** it gets "Update needed", not garbled cars.

Each has a test in the task that owns it: 1 → Task 1 (`lobby grace keeps host`); 2 → Task 8 (`host handover moves ai`); 3 → Task 4 (`head-on bump counted once each side`); 4 → Task 3 (`gap then resume`) + Task 8; 5 → Task 1 (`version mismatch refused`).

---

## Protocol (shared by Tasks 1, 3, 5, 7, 8)

**Text frames** are JSON objects with a `"t"` field.
- **Client → server:**
  - `hello{v, name, pid?}`;
  - `settings{track, laps, fill}` (host only);
  - `start{}` (host only);
  - `finish{car, time}`;
  - `end{}` (host only);
  - `ping{c}`;
  - `leave{}`.
- **Server → client:**
  - `welcome{pid, players, host, settings, phase}`;
  - `lobby{players, host, settings, phase}`;
  - `refused{reason}`, where `reason` is one of `version`, `full`, `exists`, `no_room`;
  - `start{track, laps, fill, seed, start_at, grid}`;
  - `pong{c, s}`;
  - `ended{finishes}`;
  - `dropped{pid}`;
  - `host{pid}`.
- **Field shapes:**
  - `players` is `[{pid, name, order, connected}]`.
  - `grid` is `[{car, pid|null, name}]`; `pid: null` means a computer car.
  - `phase` is `"lobby"` or `"racing"`.
- **Connecting:**
  - URL: `<server>/room/<CODE>`; add `?create=1` to create a room.
  - Create on a live room → `refused exists`. Join on a missing room → `refused no_room`.

**Binary frames** are forwarded by the server verbatim to every *other* socket in the room. Their layout is owned by `NetCodec` (Task 3):
- **Kind 1, car states:** race clock ms (u32), car count, then per car:
  - id (u8);
  - x, y, angle, vx, vy, z, vz (f32);
  - throttle, steer (s8, ×127);
  - flags (u8: boosting, airborne, finished, on_deck, in_tunnel);
  - laps_completed (s8), next_checkpoint (u8).
- **Kind 2, bump:** target car (u8), source car (u8), impulse x/y (f32), spin (f32), race clock ms (u32).

---

### Task 1: Relay server

**Files:**
- Create: `server/package.json`, `server/wrangler.jsonc`, `server/src/index.js` (Worker + `Room` Durable Object), `server/test/room.test.mjs`, `server/README.md`
- Modify: `.gitignore` (add `server/node_modules/`, `server/.wrangler/`)

**Interfaces:**
- Produces: the Protocol above, at `ws://localhost:8787/room/<CODE>` under `npx wrangler dev --port 8787`, and `npm test` in `server/`, which starts `wrangler dev` with short graces and runs `node --test`.

- [ ] **Step 1: Scaffold.**
  - `package.json` has devDependency `wrangler` (latest) and these scripts:
    - `"dev": "wrangler dev --port 8787"`;
    - `"test": "node test/run.mjs"`, which spawns `wrangler dev --port 8788 --var LOBBY_GRACE_MS:1500 --var EMPTY_ROOM_MS:1500 --var RACE_GRACE_MS:500`, waits for the port, runs `node --test test/`, then kills it.
  - `wrangler.jsonc`:
    - `name: "dirt-dash-rooms"`;
    - binding `ROOMS` → class `Room`;
    - migration `v1` `new_sqlite_classes: ["Room"]`;
    - vars with the production graces (120000 / 120000 / 5000).
- [ ] **Step 2: Write failing tests** in `server/test/room.test.mjs`. Use a helper `connect(code, {create, name, v=1, pid})` that returns `{ws, next(type)}` and awaits the next message of a type.
  - `create then join sees both players`: create `ABCD` as Asaf, join as Dana. Both get `lobby` with 2 players, `host` = Asaf's pid, orders 0 and 1.
  - `create on live room refused exists` / `join missing room refused no_room`.
  - `eleventh player refused full`.
  - `duplicate names numbered`: Dana, Dana → `Dana`, `Dana2`.
  - `name trimmed and capped`: `"  Bob  "` → `Bob`; a 20-character name → its first 12 characters. An empty name → `refused` with reason `name`. (Add `name` to the reasons.)
  - `version mismatch refused`: create with v=1, join with v=2 → `refused version`.
  - `only host may change settings or start`: Dana's `settings` is ignored (no `lobby` change); Asaf's is applied and broadcast.
  - `start broadcasts grid`:
    - settings `{track:1, laps:3, fill:4}` with 2 players → `start` has a grid of 4;
    - entries 0 and 1 are the players in join order, 2 and 3 have `pid: null` and names `CPU 1`, `CPU 2`;
    - `start_at` is at least 3000 ms ahead of server time, and `seed` is an integer;
    - fill 8 with 9 players gives a grid of 9.
  - `binary frames reach others not sender`.
  - `pong carries server time`: `ping{c:5}` → `pong{c:5, s}` with `s` close to `Date.now()`.
  - `lobby grace keeps host`:
    - Asaf (host) disconnects, and Dana stays.
    - 1000 ms later Asaf reconnects with his pid. He is still host and keeps order 0, and `connected` goes false then true.
    - Wait past 1500 ms without reconnecting → `dropped` + `host` = Dana.
  - `empty room survives grace`: the only player leaves; a join within 1000 ms succeeds. After 1500 ms+, a join gets `no_room`.
  - `race grace drops after 500ms`: during `racing`, a socket closes. Others get `dropped` after more than 500 ms. If the host dropped, `host` moves to the next by order.
  - `late joiner waits`: join while racing. The `welcome` has phase `racing`, and the joiner is not in the current grid.
  - `end returns to lobby with finishes`:
    - `finish{car:0,time:31.5}` from Asaf, then `end` from host;
    - everyone gets `ended` with that finish, then `lobby` with phase `lobby`;
    - players dropped during the race are gone.
  - `explicit leave drops immediately`.
- [ ] **Step 3: Run `npm test` in `server/`.** Expected: all FAIL (no server).
- [ ] **Step 4: Implement `server/src/index.js`.**
  - **Worker:** routes `/room/<CODE>` (with `CODE` matching `^[A-HJKMNP-Z]{4}$`) to `env.ROOMS.getByName(CODE)`. Anything else → 404; a non-upgrade → 426.
  - **`Room` sockets:** uses `ctx.acceptWebSocket(ws, [pid])` and `setWebSocketAutoResponse(ping/pong)` for transport keepalive.
  - **Storage:** room state lives in `ctx.storage` (KV API on SQLite) so it survives hibernation.
  - **Timeouts:** graces use `ctx.storage.setAlarm` for the earliest pending deadline, never `setTimeout`.
  - **Leaving:** on `webSocketClose`, mark the player disconnected with a deadline (lobby grace or race grace by phase). An explicit `leave` removes them at once.
  - **Empty room:** when the last player is removed, set a deadline after which `deleteAll()` runs. Until then a join with `create` is refused `exists`.
  - **Host:** the lowest `order` among players still present.
- [ ] **Step 5: Run `npm test`.** Expected: all PASS.
- [ ] **Step 6: Commit** `server/` and `.gitignore`: "Relay server for online rooms".

### Task 2: Ten cars and a roster-driven race

**Files:**
- Modify: `scripts/game_config.gd`, `scripts/race.gd`, `scripts/car.gd`, `scripts/dev/track_check.gd`, `scripts/audio_synth.gd` (only if needed), `scripts/ui/finish_screen.gd`, `scripts/ui/hud.gd`

**Interfaces:**
- Produces:
  - `GameConfig.CAR_COLORS` / `CAR_NAMES` hold 10 entries; the first 4 are unchanged.
  - `GameConfig.MAX_CARS := 10`, `GameConfig.NET_PROTOCOL := 1`, `GameConfig.ONLINE_SERVER_URL := ""`.
  - `Race.setup_online(track_path: String, laps: int, grid: Array, my_pid: String, is_host: bool, seed: int, touch: TouchControls) -> void`, where `grid` is the server `start.grid`.
  - Car fields set by it:
    - `Car.owner_pid: String` (`""` = computer car);
    - `Car.local: bool` (simulated here);
    - `Car.display_name: String`;
    - `Car.is_you: bool`.
  - `Race.online: bool`.
  - `get_results()` entries gain `"car"` (index) and use `display_name` when set.

- [ ] **Step 1: Write failing checks.**
  - In `track_check.gd`: `grid of 10 on every track`. For i in 0..9, `grid_slot(i).pos` has |lateral| ≤ half_width − Car.RADIUS. The checkpoint sector is the last one or 0. No two slots are closer than 2×RADIUS.
  - Under `--autotest` in `main.gd`, add `_check_online_roster()`. It builds a Race via `setup_online` with a grid of 2 players + 3 CPUs, `my_pid="a"`, `is_host=true`, and checks:
    - 5 cars;
    - the cars with `local` are car 0 and the 3 CPUs;
    - car 1 is not local and has no driver;
    - names come from the grid, and `is_you` is true only on car 0;
    - CAR_COLORS has 10 entries, all pairwise distinct by at least 0.25 in RGB distance.
- [ ] **Step 2: Run** `track_check` and `--autotest`. Expected: the new checks FAIL.
- [ ] **Step 3: Implement.**
  - **`setup()` stays as is:** it still builds 4 cars. Refactor the shared scene and car building into `_build_scene()` and `_spawn_car(i, ...)` so both setups use them.
  - **`setup_online`:**
    - computer cars get `AIDriver.new(skill, seed + i)` when `is_host`;
    - the player's own car gets `PlayerInput.new(1, touch)`;
    - remote cars get no driver and `local=false`.
  - **Simulation:** `_simulate` runs physics, walls and checkpoints only for `local` cars. Remote cars are positioned by Task 4's code.
  - **Engine voices:** when `online`, `_update_audio` sends engine voices for the player's car plus the 3 other cars nearest to it (voice index = rank 0..3, not `car_index`).
  - **Grid fit:** fix any track whose 10 slots fail by adjusting `grid_slot` spacing, not the track data, unless a track can't fit.
  - **Results:** the finish screen and HUD must handle 10 rows (shrink the row height when there are more than 4 cars).
- [ ] **Step 4: Run** `track_check`, `--autotest` and `touch_check`. Expected: PASS.
- [ ] **Step 5: Commit:** "Race supports up to 10 cars from an online grid".

### Task 3: Message codec, clock sync, remote-car smoothing

**Files:**
- Create:
  - `scripts/net/net_codec.gd` (`class_name NetCodec`);
  - `scripts/net/clock_sync.gd` (`class_name ClockSync`);
  - `scripts/net/snapshot_buffer.gd` (`class_name SnapshotBuffer`);
  - `scripts/dev/net_check.gd` (headless, same runner pattern as `touch_check.gd`: sections return `true`, and it prints `[net_check] PASS`/`FAIL`).
- Modify: `.github/workflows/deploy-web.yml` (add a net_check step like the touch check).

**Interfaces:**
- **`NetCodec`:**
  - `static func encode_states(race_ms: int, states: Array) -> PackedByteArray`. Each state is a Dictionary with keys `id, pos: Vector2, angle, vel: Vector2, z, vz, throttle, steer, boosting, airborne, finished, on_deck, in_tunnel, laps, checkpoint`.
  - `static func encode_bump(target: int, source: int, impulse: Vector2, spin: float, race_ms: int) -> PackedByteArray`.
  - `static func decode(bytes: PackedByteArray) -> Dictionary`. It returns `{kind: "states", race_ms, states: Array}`, `{kind: "bump", ...same keys as encode}`, or `{}` for malformed input.
  - `static func car_state(car: Car) -> Dictionary` and `static func apply_visuals(car: Car, s: Dictionary) -> void` (copies `throttle`, `steer`, flags and laps/checkpoint onto a remote car).
- **`ClockSync`:**
  - `func add_sample(client_send_ms: int, server_ms: int, client_recv_ms: int) -> void`;
  - `func offset_ms() -> int` (server − client, taken from the sample with the smallest round-trip);
  - `func rtt_ms() -> int`;
  - `func server_now_ms(client_now_ms: int) -> int`.
- **`SnapshotBuffer`:**
  - `func push(race_ms: int, s: Dictionary) -> void`;
  - `func sample(race_ms: float) -> Dictionary`: interpolates pos, vel, z and angle (shortest arc); extrapolates along vel for up to 250 ms past the newest snapshot, then holds; returns `{}` if empty;
  - `func newest_ms() -> int`;
  - `func extrapolated(race_ms: float) -> Dictionary` (the same, for collision use);
  - `const DELAY_MS := 100`, `const MAX_EXTRAP_MS := 250`;
  - It keeps at most 1 s of history.

- [ ] **Step 1: Write failing tests** in `net_check.gd`:
  - `states round trip`: 3 states → decode equals the input within 1e-3 (floats), throttle and steer within 1/127, and the flags exact.
  - `bump round trip`.
  - `malformed returns empty`: empty bytes, an unknown kind, or a truncated buffer.
  - `state packet size`: 10 cars < 400 bytes.
  - `clock offset picks lowest rtt`: samples (0, 1100, 200) and (1000, 2050, 1100) → offset 1000, rtt 100.
  - `interpolates between snapshots`: push t=0 pos (0,0) and t=100 pos (100,0); sample(50) → (50,0).
  - `angle takes short arc`: 3.1 → −3.1, so the midpoint is near ±π, not 0.
  - `extrapolates then holds`: newest t=100, vel (100,0) px/s, pos (100,0). sample(200) → (110,0); sample(1000) → (125,0), capped at 250 ms.
  - `gap then resume`: snapshots stop for 3000 ms, then resume. sample in the gap holds; after the new snapshot it jumps to the new data without passing through walls (pos equals the new snapshot once the new data is older than `DELAY_MS`).
  - `out of order push ignored`.
- [ ] **Step 2: Run** net_check. Expected: FAIL (classes missing).
- [ ] **Step 3: Implement** the three classes. Run `--import` so the new `class_name`s resolve.
- [ ] **Step 4: Run** net_check. Expected: PASS. Add the CI step (grep for `[net_check] PASS`).
- [ ] **Step 5: Commit:** "Net codec, clock sync and snapshot smoothing".

### Task 4: Online collisions: bumps affect both cars

**Files:**
- Create: `scripts/net/bump_book.gd` (`class_name BumpBook`)
- Modify: `scripts/race.gd`, `scripts/dev/net_check.gd`

**Interfaces:**
- **`BumpBook`:**
  - `func note_local(a: int, b: int, race_ms: int) -> void` (a hit detected here);
  - `func should_apply_remote(target: int, source: int, race_ms: int) -> bool`: false if this pair was noted locally within 150 ms; it also notes the pair so a later local detection is skipped;
  - `func local_is_new(a: int, b: int, race_ms: int) -> bool`: false if this pair was applied from the network within 150 ms;
  - `const WINDOW_MS := 150`.
- **`Race` (online):**
  - `signal bump_out(bytes: PackedByteArray)`;
  - `func apply_bump(d: Dictionary) -> void` (a decoded kind-2 bump);
  - `static func collide_pair(a_pos, a_vel, a_fwd, b_pos, b_vel, b_fwd) -> Dictionary`, extracted from `_collide_cars`. It returns `{hit: bool, push_a: Vector2, push_b: Vector2, dv_a: Vector2, dv_b: Vector2, spin_a, spin_b, strength}` so that both paths share one formula.
  - `_collide_cars` keeps today's behaviour offline (it uses `collide_pair`).

- [ ] **Step 1: Write failing tests** in net_check:
  - `collide_pair matches offline formula`: for two fixed overlapping cars, the result equals what the old `_collide_cars` produced. Record the expected numbers from the current code before refactoring.
  - `head-on bump counted once each side`:
    - Simulate device A (owns car 0) and device B (owns car 1), each with its own BumpBook.
    - Both detect the contact locally at t=1000 and t=1020. Each applies its own half and sends a bump.
    - The receipt of the other's bump at t=1060 → `should_apply_remote` is false on both.
    - Each car's velocity changed exactly once.
  - `one-sided detection still moves both`: only A detects it; B receives the bump → B applies it; B's later local detection at t=1080 → `local_is_new` false.
  - `window expires`: the same pair 400 ms later counts again.
- [ ] **Step 2: Run** net_check. Expected: FAIL.
- [ ] **Step 3: Implement.**
  - When `online`, for each local car × each other car (local–local pairs use the offline formula on both):
    - remote position = `SnapshotBuffer.extrapolated(now_ms + rtt/2)`;
    - on a hit:
      - apply the local car's half;
      - if `BumpBook.local_is_new`, emit `bump_out` with `encode_bump(target=remote car, source=local car, dv_b, spin_b, now_ms)`;
      - note it.
  - `apply_bump`: if `should_apply_remote`, add the velocity change and spin to the target car (which must be local here), and play the burst/thud.
  - Skip `hitstop` when `online`.
- [ ] **Step 4: Run** net_check, `--autotest` (offline collisions unchanged) and track_check. Expected: PASS.
- [ ] **Step 5: Commit:** "Online bumps push both cars, counted once".

### Task 5: NetSession client

**Files:**
- Create: `scripts/net/net_session.gd` (`class_name NetSession extends Node`), `scripts/net/session_store.gd` (`class_name SessionStore`)
- Modify: `scripts/game_settings.gd` (add `player_name: String`, saved and loaded and validated as a String)

**Interfaces:**
- **`NetSession`:**
  - Signals:
    - `lobby_changed(players: Array, host_pid: String, settings: Dictionary, phase: String)`;
    - `refused(reason: String)`;
    - `connection_failed()`;
    - `race_started(start: Dictionary)`;
    - `binary_received(bytes: PackedByteArray)`;
    - `race_ended(finishes: Array)`;
    - `player_dropped(pid: String)`;
    - `host_changed(pid: String)`.
  - Methods:
    - `func create_room(server: String, name: String) -> String` (returns the code);
    - `func join_room(server: String, code: String, name: String) -> void`;
    - `func send_settings(track: int, laps: int, fill: int)`;
    - `func send_start()`;
    - `func send_finish(car: int, time: float)`;
    - `func send_end()`;
    - `func send_binary(bytes: PackedByteArray)`;
    - `func leave()`;
    - `func is_host() -> bool`;
    - `func server_now_ms() -> int`.
  - Fields: `pid: String`, `code: String`, `clock: ClockSync`.
  - Behaviour:
    - It polls in `_process`.
    - It pings 5× in the first 2 s after `welcome`, then every 10 s in the lobby, and not during races.
    - It auto-reconnects (0.5 s, 1 s, 2 s, then every 2 s) with the stored pid while `code` is set and `leave()` hasn't been called.
    - `connection_failed` fires if the first connect fails, or reconnecting gives up after 120 s.
- **`SessionStore`:**
  - `static func save(code: String, pid: String)`, `static func load() -> Dictionary`, `static func clear()`.
  - On the web it uses `sessionStorage` via `JavaScriptBridge.eval`; elsewhere a static in memory.
- `static func make_code(rng: RandomNumberGenerator) -> String` (on NetSession).

- [ ] **Step 1: Write failing tests.**
  - In net_check (no server): `make_code alphabet`, 1000 codes, all match `^[A-HJKMNP-Z]{4}$`. `name validation` via `GameSettings.player_name` round trip and type guard: a non-String stored value → "".
  - Create `scripts/dev/online_check.gd`, run as the main game: `--headless --path . -- --online-check=ws://localhost:8788`. It drives `NetSession` objects inside `main.gd` (`Sfx` present) and covers:
    - `two sessions join and see each other`;
    - `reconnect keeps pid` (force-close the socket via a test hook `NetSession._debug_drop()` and expect the same pid and order in the next `lobby`);
    - `refused version` (override `NetSession.protocol` to 2).
  - It prints `[online_check] PASS`/`FAIL`.
  - `server/test/run.mjs` gains an option to keep `wrangler dev` running while a command runs: `node test/run.mjs --with "<cmd>"`.
- [ ] **Step 2: Run both.** Expected: FAIL.
- [ ] **Step 3: Implement** `NetSession`, `SessionStore`, and the `GameSettings.player_name` field.
- [ ] **Step 4: Run** net_check and `cd server && node test/run.mjs --with "<godot> --headless --path .. -- --online-check=ws://localhost:8788"`. Expected: PASS.
- [ ] **Step 5: Commit:** "NetSession: rooms, reconnect, clock sync".

### Task 6: Online menus and lobby

**Files:**
- Create: `scripts/ui/online_menu.gd` (`class_name OnlineMenu extends Control`): name, CREATE/JOIN, code entry, lobby, messages.
- Modify: `scripts/ui/main_menu.gd` (ONLINE button, hidden when `GameConfig.ONLINE_SERVER_URL == ""` and no `--online-server` override), `scripts/main.gd` (Mode `ONLINE`, update hold).

**Interfaces:**
- **`OnlineMenu` signals:**
  - `create_pressed(name: String)`;
  - `join_pressed(name: String, code: String)`;
  - `settings_changed(track: int, laps: int, fill: int)`;
  - `start_pressed()`;
  - `leave_pressed()`.
- **`OnlineMenu` methods:**
  - `func show_lobby(code, players, host_pid, my_pid, settings, phase)`;
  - `func show_message(text: String, can_retry: bool)`;
  - `func show_update_needed()` (button → `_pwa_update` / page reload);
  - `func apply_touch_mode()`.
- **`main.gd`:**
  - `Mode.ONLINE`;
  - `var _net: NetSession`;
  - `var server_url: String` (from `--online-server=` or `GameConfig.ONLINE_SERVER_URL`);
  - `_apply_waiting_update()` does nothing while `mode == Mode.ONLINE` or an online race is running.

- [ ] **Step 1: Write failing tests** in `--autotest` (`_check_online_menu()`):
  - with `server_url` empty, the ONLINE button is hidden; with a test URL, it's visible;
  - the lobby view for a non-host hides the START button and the settings controls, and for the host shows them;
  - fill cycles OFF → FILL TO 4 → FILL TO 8 → OFF;
  - `show_message` shows the exact copy from Global Constraints;
  - an update waiting while `mode == ONLINE` does not call `_pwa_update`; after leaving online mode back to the menu it does (extend `_check_web_update_path`);
  - the name field is capped at 12 characters, and the code field forces upper case and accepts only alphabet letters (max 4).
- [ ] **Step 2: Run** `--autotest`. Expected: the new checks FAIL.
- [ ] **Step 3: Implement.**
  - `LineEdit` for name and code (it opens the phone keyboard).
  - Sizes follow the touch-mode rules; the layout is centred with `UIStyle.center_in`.
  - The room code is shown large.
  - Main menu ONLINE → `OnlineMenu`.
  - The connection-failure and refused reasons map to the exact copy:
    - `full` → "Room is full";
    - `no_room` → "No room with that code";
    - `exists` → retry with a new code silently;
    - `version` → `show_update_needed()`;
    - `name` → "Enter a name".
- [ ] **Step 4: Run** `--autotest`, touch_check, and windowed `--shot` screenshots of the lobby at 1280×720 and 915×412 in touch mode. Look at them.
- [ ] **Step 5: Commit:** "Online menu and lobby".

### Task 7: Online race loop

**Files:**
- Modify: `scripts/main.gd`, `scripts/race.gd`, `scripts/car.gd` (faded "disconnected" look; "YOU" marker and name tags drawn above cars when `online`)

**Interfaces:**
- **Consumes:** Tasks 2–6.
- **Produces in `Race`:**
  - `signal states_out(bytes)`;
  - `signal finish_out(car: int, time: float)`;
  - `signal end_out()` (host only);
  - `func receive(bytes: PackedByteArray)` (dispatches states/bumps);
  - `func on_dropped(pid: String)` (removes those cars);
  - `func set_owner_ai(is_host: bool)` (Task 8);
  - `var race_clock_ms: int` (derived from the shared start moment).

- [ ] **Step 1: Write failing tests.** Extend `online_check.gd` with a race between two clients against the local server, using `--fixed-fps 60` and AI-driven "player" cars (the same trick as `demo_humans`):
  - `countdown ends together`: both races' `state` becomes RACING within 50 ms of each other in server time.
  - `each sees the other move`: after 3 s of racing, client A's remote copy of car 1 is within 40 px of B's local car 1, compared at the same race clock (allowing for the 100 ms delay).
  - `forced bump moves both`: teleport A's car 0 next to car 1 with a closing speed of 150 px/s → both clients' car 1 and car 0 velocities change once.
  - `finish and results`: force-finish both cars (set laps) → both get `race_ended` with 2 finishes ordered by time → back in the lobby.
  - `race end 30s rule`: offline unit test in `--autotest`. Given player finish times 10.0 and none, end is decided at 40.0. Given both done at 10.0 and 12.0, end at 14.5. Implement this as `static func online_end_time(first_finish: float, all_done_at: float) -> float` on `Race`, where -1 means not yet.
  - `dropped car removed`: B leaves → A's car 1 is removed within the race grace.
  - `frozen car faded`: no states for car 1 for more than 250 ms → `Car.net_stale` true (drawn faded, collisions skipped); on resume it's false.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.**
  - **Start:** on `race_started`, `main.gd` builds a Race with `setup_online` and sets the countdown so RACING begins at `start_at` (from `server_now_ms`).
  - **Each physics tick:**
    - every 4th tick (15 Hz at 60 fps), emit `states_out` for the local cars → `_net.send_binary`;
    - position remote cars from `SnapshotBuffer.sample(race_clock_ms - DELAY_MS)`.
  - **Finishing:** `finish_out` → `send_finish`. The host evaluates `online_end_time` and calls `send_end`.
  - **Results:** `race_ended` → results screen (all cars) → LOBBY button.
  - **Disconnects:** `player_dropped` → `on_dropped`.
  - **Visuals:** the "YOU" marker and name tags are drawn only when `online`.
- [ ] **Step 4: Run** online_check, `--autotest`, net_check, touch_check and track_check. Expected: PASS.
- [ ] **Step 5: Commit:** "Online races: sync, finish, results".

### Task 8: Computer drivers and host handover

**Files:**
- Modify: `scripts/race.gd`, `scripts/main.gd`, `scripts/dev/online_check.gd`

**Interfaces:**
- **Consumes:** `NetSession.host_changed`.
- **Produces:** `Race.set_owner_ai(is_host)`.
  - It becomes the owner of every computer car not yet finished.
  - It sets `local=true` and seeds the car's state from its latest snapshot (pos, vel, angle, z, laps, checkpoint).
  - It gives the car an `AIDriver.new(skill, seed + car)` and clears its snapshot buffer.

- [ ] **Step 1: Write failing tests** in online_check:
  - `host handover moves ai`:
    - 3 clients, fill 4 (one CPU car), race running;
    - the host leaves;
    - within race grace + 1 s, the new host owns the CPU car;
    - the third client sees the CPU car's position keep changing over the next 2 s, never frozen for more than 500 ms after the handover.
  - `non-host never simulates ai`: on non-hosts, CPU cars have `local == false` throughout.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.** The host's state packets include its CPU cars, and `host_changed` → `race.set_owner_ai(_net.is_host())`.
- [ ] **Step 4: Run** the full suite. Expected: PASS.
- [ ] **Step 5: Commit:** "Computer drivers online, host handover".

### Task 9: CI, deploy, docs

**Files:**
- Modify: `.github/workflows/deploy-web.yml`, `README.md`, `scripts/game_config.gd` (server URL after deploy), `server/README.md`

- [ ] **Step 1: Add a CI job** `online` that:
  - installs Node 24;
  - runs `npm ci` and `npm test` in `server/`;
  - runs `node test/run.mjs --with "<godot> --headless --path .. --fixed-fps 60 -- --online-check=ws://localhost:8788 | tee online_check.log"`;
  - greps for `[online_check] PASS`.
  - The web deploy depends on it.
- [ ] **Step 2: Push the branch** (the user has asked for this work; the PR flow is as before) and confirm CI is green.
- [ ] **Step 3: Deploy the server.**
  - **STOP and ask the user** to run `! cd server && npx wrangler login` (one-time, in their browser).
  - Then run `npx wrangler deploy`, and record the `workers.dev` URL in `GameConfig.ONLINE_SERVER_URL` as `wss://…`.
  - Commit "Point the game at the online server".
- [ ] **Step 4: Docs.**
  - README section "Online races": how to play, room codes, and the free-plan note (about 3–4 h of full 10-car racing per day).
  - `server/README.md`: dev, test and deploy commands.
- [ ] **Step 5: Open the PR** with a test plan and a real-device checklist (3+ devices, one on mobile data; host backgrounds the game to share the code; host leaves mid-race with computer drivers). **Merge only on the user's say-so.**
