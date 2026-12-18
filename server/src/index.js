// Dirt Dash online rooms: one Durable Object per 4-letter room code.
// Keeps the lobby (players, host, settings, phase) and forwards binary race
// frames to everyone else in the room. It knows nothing about racing.
import { DurableObject } from "cloudflare:workers";

const CODE_RE = /^[A-HJKMNP-Z]{4}$/;
const MAX_PLAYERS = 10;
const MAX_CARS = 10;
const NAME_MAX = 12;
const START_LEAD_MS = 5000;
// Abuse limits: a race state frame is at most ~350 bytes (10 cars).
const MAX_BINARY = 512;
const RATE_WINDOW_MS = 1000;
const RATE_MAX = 60;           // messages per socket per window (a racer sends ~16)
const MAX_RACE_TIME = 3600;    // seconds
// Defaults for timings the tests shorten (wrangler vars).
const DEFAULTS = {
  FINISH_END_MS: 32000,    // backstop: end the race this long after the first finish
  LAP_CAP_MS: 180000,      // backstop: a race can't run longer than laps x this
  HOST_SILENT_MS: 3000,    // a racing host silent this long hands over
  JOIN_TIMEOUT_MS: 10000,  // a socket must say hello within this
};

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const m = url.pathname.match(/^\/room\/([A-Z]{4})$/);
    if (!m || !CODE_RE.test(m[1])) return new Response("Not found", { status: 404 });
    if (request.headers.get("Upgrade") !== "websocket") {
      return new Response("Expected WebSocket", { status: 426 });
    }
    return env.ROOMS.getByName(m[1]).fetch(request);
  },
};

export class Room extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.room = null;
    this.heard = new Map();   // pid -> last message time (in memory)
    this.rate = new Map();    // socket -> {start, n}
  }

  num(name) {
    const v = Number(this.env[name]);
    return Number.isFinite(v) ? v : DEFAULTS[name];
  }

  grace(kind) {
    const v = { lobby: this.env.LOBBY_GRACE_MS, empty: this.env.EMPTY_ROOM_MS, race: this.env.RACE_GRACE_MS }[kind];
    return Number(v);
  }

  async load() {
    if (!this.room) this.room = (await this.ctx.storage.get("room")) ?? fresh();
    return this.room;
  }

  async save() {
    await this.ctx.storage.put("room", this.room);
    await this.scheduleAlarm();
  }

  async fetch(request) {
    const create = new URL(request.url).searchParams.get("create") === "1";
    const [client, server] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(server);
    server.serializeAttachment({ pid: null, create, at: Date.now() });
    await this.load();
    await this.scheduleAlarm();   // closes it if it never says hello
    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws, message) {
    const att = ws.deserializeAttachment() ?? {};
    if (this.flooding(ws)) {
      try { ws.close(1008, "flood"); } catch { /* closing */ }
      return;
    }
    if (att.pid) this.heard.set(att.pid, Date.now());
    if (typeof message !== "string") {
      if (att.pid && message.byteLength <= MAX_BINARY) {
        this.forward(ws, message);
        await this.checkHost(att.pid);
      }
      return;
    }
    let msg;
    try { msg = JSON.parse(message); } catch { return; }
    if (!msg || typeof msg.t !== "string") return;
    const room = await this.load();
    if (!att.pid) {
      if (msg.t === "hello") await this.hello(ws, att, msg);
      return;
    }
    const me = room.players.find((p) => p.pid === att.pid);
    if (!me) return;
    const isHost = hostOf(room) === me.pid;
    switch (msg.t) {
      case "ping":
        ws.send(JSON.stringify({ t: "pong", c: msg.c, s: Date.now() }));
        break;
      case "settings":
        if (isHost && room.phase === "lobby") {
          room.settings = cleanSettings(msg, room.settings);
          await this.save();
          this.broadcastLobby();
        }
        break;
      case "start":
        if (isHost && room.phase === "lobby") await this.start(room);
        break;
      case "finish": {
        if (room.phase !== "racing" || !Number.isInteger(msg.car)) break;
        const slot = (room.grid ?? []).find((g) => g.car === msg.car);
        const mine = slot && (slot.pid === me.pid || (slot.pid === null && isHost));
        const t = msg.time;
        if (!mine || typeof t !== "number" || !Number.isFinite(t) || t <= 0 || t > MAX_RACE_TIME) break;
        if (room.finishes[msg.car] !== undefined) break;
        if (Object.keys(room.finishes).length === 0) {
          room.endAt = Math.min(room.endAt, Date.now() + this.num("FINISH_END_MS"));
        }
        room.finishes[msg.car] = t;
        await this.save();
        break;
      }
      case "end":
        if (isHost && room.phase === "racing") await this.end(room);
        break;
      case "leave":
        ws.serializeAttachment({ ...att, pid: null });
        await this.remove(room, me.pid);
        ws.close(1000, "left");
        break;
    }
  }

  async hello(ws, att, msg) {
    const room = await this.load();
    const refuse = (reason) => {
      ws.send(JSON.stringify({ t: "refused", reason }));
      ws.close(1000, reason);
    };
    const v = Number.isInteger(msg.v) ? msg.v : -1;
    const name = cleanName(msg.name);
    if (att.create) {
      if (room.created) return refuse("exists");
      if (!name) return refuse("name");
      Object.assign(room, fresh(), { created: true, v });
    } else {
      if (!room.created) return refuse("no_room");
      if (v !== room.v) return refuse("version");
    }
    // Taking a place back needs its secret token, not just the public id.
    let me = msg.pid && typeof msg.token === "string"
      ? room.players.find((p) => p.pid === msg.pid && p.token === msg.token) : null;
    if (me) {
      // Reconnect: take the place back, and retire any older socket.
      for (const other of this.socketsOf(me.pid)) {
        other.serializeAttachment({ ...other.deserializeAttachment(), pid: null });
        other.close(1000, "replaced");
      }
      me.connected = true;
      me.deadline = null;
    } else {
      if (!name) return refuse("name");
      if (room.players.length >= MAX_PLAYERS) return refuse("full");
      me = {
        pid: crypto.randomUUID(),
        token: crypto.randomUUID(),
        name: uniqueName(name, room.players),
        order: room.nextOrder++,
        connected: true,
        deadline: null,
      };
      room.players.push(me);
      if (!room.host) room.host = me.pid;
    }
    room.emptyAt = null;
    ws.serializeAttachment({ ...att, pid: me.pid });
    await this.save();
    this.heard.set(me.pid, Date.now());
    ws.send(JSON.stringify({ t: "welcome", pid: me.pid, token: me.token, ...lobbyView(room) }));
    this.broadcastLobby();
  }

  async start(room) {
    const players = room.players.filter((p) => p.connected).sort((a, b) => a.order - b.order);
    const grid = players.slice(0, MAX_CARS).map((p, i) => ({ car: i, pid: p.pid, name: p.name }));
    const total = Math.min(MAX_CARS, Math.max(grid.length, room.settings.fill));
    for (let i = grid.length, n = 1; i < total; i++, n++) grid.push({ car: i, pid: null, name: `CPU ${n}` });
    const startAt = Date.now() + START_LEAD_MS;
    room.phase = "racing";
    room.finishes = {};
    room.grid = grid;
    room.startAt = startAt;
    room.endAt = startAt + room.settings.laps * this.num("LAP_CAP_MS");
    await this.save();
    this.broadcast({
      t: "start", ...room.settings, grid,
      seed: Math.floor(Math.random() * 2 ** 31),
      start_at: startAt,
    });
    this.broadcastLobby();
  }

  async end(room) {
    const finishes = Object.entries(room.finishes)
      .map(([car, time]) => ({ car: Number(car), time }))
      .sort((a, b) => a.time - b.time);
    room.phase = "lobby";
    room.finishes = {};
    room.grid = null;
    room.startAt = null;
    room.endAt = null;
    await this.save();
    this.broadcast({ t: "ended", finishes });
    this.broadcastLobby();
  }

  async webSocketClose(ws, code, reason) {
    // Answer the close so the client doesn't sit waiting for it.
    try { ws.close(code === 1005 || code === 1006 ? 1000 : code, reason); } catch { /* already closed */ }
    await this.lost(ws);
  }

  async webSocketError(ws) {
    await this.lost(ws);
  }

  async lost(ws) {
    const att = ws.deserializeAttachment() ?? {};
    if (!att.pid) return;
    ws.serializeAttachment({ ...att, pid: null });
    const room = await this.load();
    const me = room.players.find((p) => p.pid === att.pid);
    if (!me || this.socketsOf(me.pid).length > 0) return;
    me.connected = false;
    me.deadline = Date.now() + this.grace(room.phase === "racing" ? "race" : "lobby");
    await this.save();
    this.broadcastLobby();
  }

  async remove(room, pid) {
    const before = hostOf(room);
    room.players = room.players.filter((p) => p.pid !== pid);
    if (room.players.length === 0) room.emptyAt = Date.now() + this.grace("empty");
    await this.save();
    this.broadcast({ t: "dropped", pid });
    const after = hostOf(room);
    if (after) room.host = after;
    if (after && after !== before) this.broadcast({ t: "host", pid: after });
    this.broadcastLobby();
    // Nobody left from the grid: the race is over.
    if (room.phase === "racing" && !(room.grid ?? []).some((g) => g.pid && room.players.some((p) => p.pid === g.pid))) {
      await this.end(room);
    }
  }

  /** During a race, a host whose game has gone quiet (tab hidden, frozen
   * connection) hands the room to the first player still sending. */
  async checkHost(fromPid) {
    const room = await this.load();
    const now = Date.now();
    if (room.phase !== "racing" || !room.startAt || now < room.startAt) return;
    const host = hostOf(room);
    if (!host || host === fromPid) return;
    const since = Math.max(this.heard.get(host) ?? 0, room.startAt);
    if (now - since <= this.num("HOST_SILENT_MS")) return;
    const live = [...room.players].sort((a, b) => a.order - b.order)
      .find((p) => p.connected && now - (this.heard.get(p.pid) ?? 0) < 1000);
    if (!live || live.pid === host) return;
    room.host = live.pid;
    await this.save();
    this.broadcast({ t: "host", pid: live.pid });
    this.broadcastLobby();
  }

  flooding(ws) {
    const now = Date.now();
    let r = this.rate.get(ws);
    if (!r || now - r.start >= RATE_WINDOW_MS) { r = { start: now, n: 0 }; this.rate.set(ws, r); }
    r.n += 1;
    return r.n > RATE_MAX;
  }

  async alarm() {
    const room = await this.load();
    const now = Date.now();
    const timeout = this.num("JOIN_TIMEOUT_MS");
    for (const s of this.ctx.getWebSockets()) {
      const a = s.deserializeAttachment() ?? {};
      if (!a.pid && a.at && now - a.at >= timeout) {
        try { s.close(1000, "no hello"); } catch { /* closing */ }
      }
    }
    if (room.phase === "racing" && room.endAt && room.endAt <= now) await this.end(room);
    for (const p of [...room.players]) {
      if (p.deadline !== null && p.deadline <= now) await this.remove(room, p.pid);
    }
    if (room.emptyAt !== null && room.emptyAt <= now && room.players.length === 0) {
      this.room = fresh();
      await this.ctx.storage.deleteAll();
      return;
    }
    await this.scheduleAlarm();
  }

  async scheduleAlarm() {
    const room = this.room;
    const times = room.players.map((p) => p.deadline).filter((d) => d !== null);
    if (room.emptyAt !== null) times.push(room.emptyAt);
    if (room.phase === "racing" && room.endAt) times.push(room.endAt);
    const timeout = this.num("JOIN_TIMEOUT_MS");
    for (const s of this.ctx.getWebSockets()) {
      const a = s.deserializeAttachment() ?? {};
      if (!a.pid && a.at) times.push(a.at + timeout);
    }
    if (times.length) await this.ctx.storage.setAlarm(Math.max(Math.min(...times), Date.now() + 50));
    else await this.ctx.storage.deleteAlarm();
  }

  socketsOf(pid) {
    return this.ctx.getWebSockets().filter((s) => s.deserializeAttachment()?.pid === pid);
  }

  joinedSockets() {
    return this.ctx.getWebSockets().filter((s) => s.deserializeAttachment()?.pid);
  }

  forward(from, data) {
    for (const s of this.joinedSockets()) if (s !== from) trySend(s, data);
  }

  broadcast(msg) {
    const text = JSON.stringify(msg);
    for (const s of this.joinedSockets()) trySend(s, text);
  }

  broadcastLobby() {
    this.broadcast({ t: "lobby", ...lobbyView(this.room) });
  }
}

function fresh() {
  return {
    created: false, v: 0, players: [], nextOrder: 0,
    settings: { track: 0, laps: 3, fill: 0 },
    phase: "lobby", grid: null, finishes: {}, emptyAt: null,
    host: null, startAt: null, endAt: null,
  };
}

function hostOf(room) {
  if (room.host && room.players.some((p) => p.pid === room.host)) return room.host;
  let best = null;
  for (const p of room.players) if (!best || p.order < best.order) best = p;
  return best ? best.pid : null;
}

function lobbyView(room) {
  return {
    players: [...room.players].sort((a, b) => a.order - b.order)
      .map(({ pid, name, order, connected }) => ({ pid, name, order, connected })),
    host: hostOf(room),
    settings: room.settings,
    phase: room.phase,
  };
}

function cleanName(raw) {
  if (typeof raw !== "string") return "";
  // eslint-disable-next-line no-control-regex
  return raw.replace(/[\u0000-\u001f\u007f]/g, "").trim().slice(0, NAME_MAX).trim();
}

function uniqueName(name, players) {
  const taken = new Set(players.map((p) => p.name));
  if (!taken.has(name)) return name;
  for (let n = 2; ; n++) {
    const suffix = String(n);
    const candidate = name.slice(0, NAME_MAX - suffix.length) + suffix;
    if (!taken.has(candidate)) return candidate;
  }
}

function cleanSettings(msg, prev) {
  const int = (v, lo, hi, d) => (Number.isInteger(v) ? Math.min(hi, Math.max(lo, v)) : d);
  return {
    track: int(msg.track, 0, 63, prev.track),
    laps: int(msg.laps, 1, 20, prev.laps),
    fill: [0, 4, 8].includes(msg.fill) ? msg.fill : prev.fill,
  };
}

function trySend(ws, data) {
  try { ws.send(data); } catch { /* socket already closing */ }
}
