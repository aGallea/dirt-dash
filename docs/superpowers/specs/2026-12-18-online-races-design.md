# Online races — design

Date: 2026-12-18 · Status: draft, awaiting approval

## Intent

Friends race each other from their own homes, each on their own device
(phone, tablet or computer), through the GitHub Pages build. One player
creates a room and shares a short code; the others join with it and pick a
name. Rooms hold up to 10 cars. Weapons (missiles, mines, gun, …) come later
and must fit this design without reworking it.

## Goals

- **Rooms by code.** CREATE ROOM gives a 4-letter code; JOIN ROOM takes one.
  Each player sets a name.
- **Up to 10 cars per race**: up to 10 players, plus optional computer
  drivers.
- **Computer drivers are the host's choice** in the lobby:
  OFF / FILL TO 4 / FILL TO 8. They fill only empty places (3 friends +
  FILL TO 8 = 3 players + 5 computer cars). With 8 or more players they add
  nothing.
- **Steering feels exactly like single-player** on every device, whatever the
  connection.
- **Car-to-car bumps affect both cars.** Ramming and blocking are real
  tactics.
- **The race survives the host dropping out.**
- **Any device can join**: phones (touch controls), tablets, computers
  (keyboard). They can be mixed in one room.
- **Free to run** for a group of friends, on Cloudflare's free plan.

## Non-goals

- Weapons (later). This design only reserves how they will work (see
  "Weapons later").
- Public matchmaking, room browsing, accounts, leaderboards, chat.
- Spectating, or joining a race already under way.
- Two players on one device in an online race.
- Cheat prevention. Players are friends.

## Anti-goals

- Steering delay. A design where your own car waits for the network is a
  failure even if it is "fair".
- One player's bad connection ending the race for everyone.
- Running costs that grow without anyone noticing. The design must stay
  within the free plan for normal use among friends, and degrade visibly
  rather than bill silently.
- Breaking single-player, 2-player keyboard, or phone play.

## Approaches considered

1. **Each device runs its own car; a small relay server passes messages
   (chosen).** It is built on a Cloudflare Worker plus one Durable Object per
   room, with WebSockets. Your car never waits for the network. Other cars
   are shown slightly behind and smoothed. The server only forwards messages
   and knows no game rules.
   Trade-offs: bumps are approximate (handled below); anyone could fake
   their own position.
2. **The host's device runs the whole race; the others send button presses
   and get the result back.** Bumps are perfect, but every non-host player
   feels network delay on steering, and the race dies with the host.
   Rejected: it breaks the first anti-goal.
3. **Same as 1, but over Supabase Realtime instead of our own relay.** No
   server code, but free-tier message limits are tighter and harder to
   predict for 10 cars at 15 updates a second, and room-code logic has to
   live in the clients. Rejected: it gains little over 1.

The user picked 1.

## Design

### Pieces

- **Game client.** The existing Godot web build on GitHub Pages, plus an
  online mode. It uses Godot's `WebSocketPeer`, which the web export
  supports. It must connect with `wss://`, because the page is https.
- **Relay server** in a new folder `server/`:
  - A Cloudflare Worker routes `wss://<worker>/room/<CODE>` to the Durable
    Object named after the room code.
  - **Accepting sockets:** the Durable Object uses the WebSocket Hibernation
    API (`ctx.acceptWebSocket`). Ping/pong uses `setWebSocketAutoResponse`
    so idle lobbies cost no compute.
  - **State it keeps:**
    - the player list (id, name, join order);
    - who the host is;
    - the lobby settings;
    - the race phase (lobby / countdown / racing / results);
    - the finish times.
  - **What it does:**
    - forwards race messages to everyone else in the room;
    - enforces the 10-player limit;
    - picks a new host when the current one leaves;
    - de-duplicates names.
  - It knows nothing about tracks or physics.
- **Deploy.** The server is deployed with `wrangler`. The user runs a
  one-time Cloudflare login. The client gets the server URL from a constant
  in the game.

### Room codes and names

- **Codes:** 4 letters from an alphabet without look-alikes (no O/0, I/1/L).
  The client generates one on CREATE. If the room already exists and is
  active, the server refuses and the client retries with another code.
- **Lifetime:** a room is deleted (its storage cleared) when the last player
  leaves.
- **Names:** 1–12 characters, trimmed. The name is remembered in
  `GameSettings`. Duplicate names in a room get a number added by the server
  (Dana, Dana2).

### Screens

```
MENU → ONLINE → NAME (prefilled from last time)
   ├─ CREATE ROOM → LOBBY (you are host, code shown large)
   └─ JOIN ROOM   → enter code → LOBBY

LOBBY  K7QX
  Asaf (host) · Dana · Omer …          (up to 10)
  Track: Red Canyon   Laps: 3           (host can change; others see it)
  Computer drivers: OFF | FILL TO 4 | FILL TO 8   (host only)
  START (host only)        LEAVE
RACE → RESULTS (order + times, all cars) → back to LOBBY
```

- All of it must work by touch and by keyboard. It follows the existing
  touch-mode sizing from the phone-controls work.
- Entering a name or code uses Godot's `LineEdit`, which opens the phone
  keyboard on the web build.

### Race start

- The host presses START. The server records the start, picks a random seed,
  fixes the grid order, and broadcasts `start {track, laps, grid, seed,
  start_at}`.
- `start_at` is a server timestamp. Each client estimates its clock offset
  to the server from the ping round-trips made while in the lobby. The
  countdown therefore ends at the same moment on every device, give or take
  the delay estimate.
- **Grid order:** players in join order, then computer cars, using
  `track.grid_slot(i)` for i in 0..9.
- The existing "humans start at the back" rule is replaced online by this
  fixed order.

### During the race: who runs what

- **Each device runs only its own car**, with the existing `Car` physics,
  walls, track surfaces, jumps and checkpoints.
- **The host's device also runs the computer cars**, with the existing
  `AIDriver`.
- **Every other car is a "remote car":**
  - a `Car` with no driver, whose position, angle, speed, height and visual
    state come from the network;
  - it does not run its own physics.
- **State messages:**
  - Each device sends a state message for each car it owns 15 times a
    second:
    - position, angle, velocity, height and vertical speed;
    - throttle and steer (for wheel and engine visuals);
    - boosting, airborne, lap, checkpoint, finished.
  - The messages are binary and small, under 64 bytes per car.
  - The host batches its computer cars into its own message, so cost scales
    with devices, not cars.
- **Smoothing remote cars:**
  - A remote car is drawn about 100 ms behind the newest data, interpolated
    between the two surrounding states. That's the standard
    interpolation-buffer approach.
  - If data runs out, it is extrapolated along its velocity for up to
    250 ms, then held still.

### Bumps affect both cars

- **Detecting contact:**
  - Each device checks its own cars against every remote car, using the
    remote car's *extrapolated current* position (its last state moved
    forward by the measured one-way delay).
  - This is not the 100 ms-behind drawing position, so both devices see
    roughly the same contact.
  - It uses the same overlap and `z`-difference rules as
    `Race._collide_cars()`.
- **Applying the bump:**
  - On contact, the device applies the existing impulse and spin to its own
    car only. It never moves the remote car itself.
  - It sends `bump {target_car, impulse_vector, spin, contact_id}` to the
    owner of the other car.
  - The receiving device applies that impulse to its car, unless it already
    detected the same contact itself in the last 150 ms. The same pair of
    cars counts as the same contact. This avoids double-counting.
  - Result: both cars always react. The faster car shoves harder, as today.
- **Effects:** the dust and spark bursts, thud and shake happen on each
  device that sees the contact, as today.
- **Known imperfection, accepted:**
  - With 50–100 ms between devices, a bump can occasionally look slightly
    off.
  - A hair-close pass can occasionally count as contact on one side only.
    The other car then still receives the push through the bump message.
  - Bumps are therefore never lost, but they are sometimes a bit late.

### Finishing and results

- Each device reports `finish {car, race_time}` for the cars it owns,
  measured from the shared start moment.
- The server orders the results by time and broadcasts them.
- **When the race ends** (my call):
  - 2.5 seconds after every connected *player* has finished, as today's
    `_check_race_end` does for humans; or
  - 30 seconds after the first player finishes, so one slow or stuck player
    can't hold everyone.
  - The host's device decides and announces it through the server.
  - Cars still running are then placed by progress (lap, then distance), as
    today.
- Results show all cars with name, colour, place and time.

### Host handover

- **Who becomes host:** if the host leaves or drops out, the server picks
  the next player in join order as host and tells everyone.
- **In the lobby:** the new host gets the host controls.
- **Mid-race:**
  - The new host's device takes ownership of the computer cars, starting
    from their last received states.
  - It runs them with new `AIDriver`s from the shared seed.
  - The other devices change nothing.
- **Accepted:** the computer cars may hitch for a moment at the handover.

### Connection loss

- **Reconnecting:** a device that loses its connection retries
  automatically, with the same room code and a player id stored for the
  session.
- **Within 5 seconds:** it reclaims its car and carries on.
- **After 5 seconds:**
  - the server removes the player;
  - their car disappears from the track for everyone;
  - the race goes on;
  - when they reconnect, they rejoin the lobby and are in the next race.
- **While waiting:** the other devices show a disconnected car frozen and
  faded, with no collisions, until it is reclaimed or removed.
- **Late joiners:** a player who joins while a race is running waits in the
  lobby (the screen says so) until it ends.
- **Lobby and empty rooms get a longer grace (my call):**
  - A host who creates a room and switches to a messaging app to share the
    code will often lose the connection (phones pause background tabs) or
    even have the page reloaded.
  - So **in the lobby**, a missing player keeps their place, and host stays
    host, for **2 minutes**.
  - **An empty room** survives 2 minutes before it is deleted, so a code
    that's just been shared stays valid.
  - The 5-second rule applies **only during a race**.
- **Surviving a page reload (my call):**
  - The player id and room code are stored for the browser tab
    (sessionStorage on the web), so they survive a reload.
  - In the lobby, a reloaded player reconnects into their place.
  - **Mid-race, a reload doesn't bring your car back:** its state is gone
    from the device. The car is removed as above, and the player waits in
    the lobby for the next race.
  - A short drop without a reload (under 5 seconds) keeps the car, because
    the device still holds its state.

### Cars, colours, audio

- **10 car colours and names.** `GameConfig.CAR_COLORS` and `CAR_NAMES` grow
  to 10 clearly different colours.
  - Single-player and the attract demo keep 4 cars and the same first four
    colours.
  - Online, the name shown is the player's name; computer cars keep colour
    names.
- **Grid of 10.** `grid_slot` already lays out rows of two behind the line.
  - The checker must confirm all 10 slots sit on the track on all 4 tracks.
  - Tracks where they don't get their slots adjusted.
- **Audio:**
  - The synth has 4 engine voices (`MAX_ENGINES`). Online, the voices go to
    your own car plus the 3 other cars nearest to it.
  - Raising the voice count is left to the builder, if the frame budget on a
    phone allows.

### Single screen

The game shows the whole track on one screen, with no camera following.
10 cars on a compact track is busy but readable.
- **Your car** gets a small marker so you can find it (for example a
  pointer arrow, or a name tag with "YOU").
- **Other cars** show their names in small text.

### Game versions and auto-update (my call)

- **No reloads while online:** while the player is in online mode (lobby,
  race, results), a waiting web update is held. It is applied when they
  leave online mode and return to the main menu, like today.
- **Version check on join:**
  - Every client sends a protocol version number when joining.
  - The server refuses a join whose version differs from the room's (set by
    whoever created it). The game shows "Update needed", with a button that
    reloads into the new build.
  - This is the one rule the server knows beyond forwarding. There is no
    attempt to stay compatible across versions.

### Other details (my calls)

- **Hitstop:** the short freeze on hard hits slows game time, which would
  knock a device off the shared race clock. It is turned off in online
  races; the shake and the sound stay.
- **Keyboard:** on a computer, online play uses the player-1 keys.
- **The ONLINE button stays hidden** until the server address is set in the
  game.

### Free-plan budget

Cloudflare's free plan allows 100,000 Durable Object requests a day. Incoming
WebSocket messages count 20 to 1, and outgoing messages are free.
- **Usage:** 10 devices × 15 messages a second ≈ 7.5 requests a second ≈
  27,000 an hour, so about **3–4 hours of full 10-device racing per day**.
- **Idle lobbies** cost almost nothing, thanks to hibernation and
  auto-response pings.
- **Compute time** (13,000 GB-s a day) is far above what this uses.
- **When the daily limit is hit**, Cloudflare refuses connections. The game
  must show "Online races are full for today — try again later" instead of
  hanging.
- **No paid plan, no billing.**

### Weapons later

- Weapons follow the same rule as cars: the device that owns the target
  decides.
- Firing sends `fire {weapon, from_car, pos, dir, seed}`. Every device draws
  the projectile.
- The victim's device decides whether its own car is hit, applies the
  effect, and announces `hit`.
- Mines are dropped objects that every device places from the `fire`
  message.
- The message types and the "owner decides" rule leave room for this
  without changes to the server.

### Testing

- **Server:**
  - unit tests with Cloudflare's local runner (`wrangler dev` / vitest pool
    for Workers);
  - covers room create/join/limit, host handover, name de-duplication, start
    broadcast, finish ordering and the 5-second removal.
- **Client logic in headless Godot checks** (like `touch_check`):
  - message encode/decode;
  - interpolation and extrapolation of remote cars;
  - bump de-duplication;
  - clock-offset estimate;
  - grid of 10 on all tracks.
- **Two-client test:**
  - a headless script runs two game clients against `wrangler dev`, races
    them through a scripted start, and checks that each sees the other move
    and that a forced bump moves both cars;
  - it runs in CI, with `wrangler dev` started next to headless Godot.
- **Real-device check before merge:** at least 3 devices, including one
  phone on mobile data.

## Left to the builder

- **Formats and file layout:** the exact message format and field sizes,
  and the file and class layout (for example `NetSession`, `RemoteCar` and
  lobby screens).
- **Tuning:** the interpolation delay and extrapolation limits (starting at
  100 ms / 250 ms), and the bump de-duplication window (starting at 150 ms).
- **Your-car marker:** its look, and how names are drawn on cars.
- **Engine voices:** whether to raise their number above 4.
- **Track fixes:** adjusting grid slots on tracks where 10 don't fit.

## Open

- **Server URL:** it isn't known until the first deploy (a `workers.dev`
  subdomain on the user's account). Until then it's a constant set after the
  user logs in to Cloudflare.
