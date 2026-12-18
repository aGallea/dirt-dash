# Dirt Dash online rooms

A small Cloudflare Worker that hosts online race rooms. There is one Durable Object per 4-letter room code. It keeps the lobby (players, host, settings, phase) and passes race messages between players. It knows nothing about racing.

```bash
npm install
npm run dev      # local relay on ws://localhost:8787
npm test         # starts a relay with short timeouts and runs test/*.test.mjs
npm run deploy   # needs a one-time `npx wrangler login`
```

The message format is described in `docs/superpowers/plans/2026-12-18-online-races.md` (Protocol).
