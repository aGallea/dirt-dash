# Dirt Dash online rooms

A small Cloudflare Worker that hosts online race rooms. There is one Durable Object per 4-letter room code. It keeps the lobby (players, host, settings, phase) and passes race messages between players. It knows nothing about racing.

```bash
npm install
npm run dev      # local relay on ws://localhost:8787
npm test         # starts a relay with short timeouts and runs test/*.test.mjs
npm run deploy   # needs a one-time `npx wrangler login`
```

Live at `wss://dirt-dash-rooms.dirt-dash-rooms.workers.dev` (the game's `GameConfig.ONLINE_SERVER_URL`).
Room URLs are `/room/<CODE>`; anything that isn't a WebSocket gets 426.

**Game clients against a relay:** `npm test -- --with "<godot> --headless --path .. -- --online-check=ws://localhost:8788"`
starts a local relay with short timeouts, runs the game's online check against it, then stops the relay.
To check the live server, run the game alone with `-- --online-check=wss://dirt-dash-rooms.dirt-dash-rooms.workers.dev`.

**Free plan:** 100,000 requests a day, and incoming WebSocket messages count 1 per 20. A 10-car race sends
about 150 messages a second, so roughly 3–4 hours of full races a day.

The message format is described in `docs/superpowers/plans/2026-12-18-online-races.md` (Protocol).
