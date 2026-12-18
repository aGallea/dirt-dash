import { test } from "node:test";
import assert from "node:assert/strict";
import { setTimeout as sleep } from "node:timers/promises";

const RELAY = process.env.RELAY ?? "ws://localhost:8788";
const ALPHA = "ABCDEFGHJKMNPQRSTUVWXYZ";
const code = () => Array.from({ length: 4 }, () => ALPHA[Math.floor(Math.random() * ALPHA.length)]).join("");

/** Opens a socket, says hello and collects messages. */
async function connect(room, { create = false, name = "P", v = 1, pid, token, hello: sayHello = true } = {}) {
  const ws = new WebSocket(`${RELAY}/room/${room}${create ? "?create=1" : ""}`);
  ws.binaryType = "arraybuffer";
  const box = [];
  const waiters = [];
  ws.addEventListener("message", (e) => {
    const m = typeof e.data === "string" ? JSON.parse(e.data) : { t: "binary", data: new Uint8Array(e.data) };
    box.push(m);
    for (const w of [...waiters]) w();
  });
  await new Promise((res, rej) => { ws.addEventListener("open", res); ws.addEventListener("error", rej); });
  const hello = { t: "hello", v, name };
  if (pid) hello.pid = pid;
  if (token) hello.token = token;
  if (sayHello) ws.send(JSON.stringify(hello));
  const c = {
    ws, box,
    send: (m) => ws.send(JSON.stringify(m)),
    /** Next not-yet-consumed message of type t (consumes it). */
    next: (t, ms = 3000) => new Promise((res, rej) => {
      const check = () => {
        const i = box.findIndex((m) => m.t === t);
        if (i >= 0) { const [m] = box.splice(i, 1); waiters.splice(waiters.indexOf(check), 1); clearTimeout(timer); res(m); return true; }
        return false;
      };
      const timer = setTimeout(() => { waiters.splice(waiters.indexOf(check), 1); rej(new Error(`timeout waiting for ${t}; have ${JSON.stringify(box.map((m) => m.t))}`)); }, ms);
      waiters.push(check);
      check();
    }),
    /** Last lobby message received within ms. */
    latestLobby: async (ms = 300) => { await sleep(ms); const l = box.filter((m) => m.t === "lobby"); return l[l.length - 1]; },
    close: () => ws.close(),
    closed: () => new Promise((res) => {
      if (ws.readyState === WebSocket.CLOSED) res();
      else ws.addEventListener("close", res);
    }),
  };
  return c;
}

async function room(n, opts = {}) {
  const r = code();
  const host = await connect(r, { create: true, name: "Asaf", ...opts });
  const hw = await host.next("welcome");
  const others = [];
  for (let i = 1; i < n; i++) {
    const c = await connect(r, { name: `P${i}` });
    c.w = await c.next("welcome");
    others.push(c);
  }
  await sleep(150);
  // Start each test with empty inboxes: join-time lobby updates are noise.
  for (const c of [host, ...others]) c.box.length = 0;
  return { r, host, hw, others };
}

test("create then join sees both players", async () => {
  const r = code();
  const a = await connect(r, { create: true, name: "Asaf" });
  const aw = await a.next("welcome");
  const d = await connect(r, { name: "Dana" });
  const dw = await d.next("welcome");
  const l = await a.latestLobby();
  assert.equal(l.players.length, 2);
  assert.equal(l.host, aw.pid);
  assert.deepEqual(l.players.map((p) => [p.name, p.order]), [["Asaf", 0], ["Dana", 1]]);
  assert.equal(dw.host, aw.pid);
  a.close(); d.close();
});

test("create on live room refused exists / join missing room refused no_room", async () => {
  const { r, host } = await room(1);
  const b = await connect(r, { create: true, name: "B" });
  assert.equal((await b.next("refused")).reason, "exists");
  const c = await connect(code(), { name: "C" });
  assert.equal((await c.next("refused")).reason, "no_room");
  host.close();
});

test("eleventh player refused full", async () => {
  const { r, host, others } = await room(10);
  const x = await connect(r, { name: "X" });
  assert.equal((await x.next("refused")).reason, "full");
  host.close(); others.forEach((o) => o.close());
});

test("duplicate names numbered", async () => {
  const r = code();
  const a = await connect(r, { create: true, name: "Dana" }); await a.next("welcome");
  const b = await connect(r, { name: "Dana" }); await b.next("welcome");
  const c = await connect(r, { name: "Dana" }); await c.next("welcome");
  const l = await a.latestLobby();
  assert.deepEqual(l.players.map((p) => p.name), ["Dana", "Dana2", "Dana3"]);
  a.close(); b.close(); c.close();
});

test("name trimmed and capped; empty refused", async () => {
  const r = code();
  const a = await connect(r, { create: true, name: "  Bob  " }); await a.next("welcome");
  const b = await connect(r, { name: "ABCDEFGHIJKLMNOPQRST" }); await b.next("welcome");
  const l = await a.latestLobby();
  assert.deepEqual(l.players.map((p) => p.name), ["Bob", "ABCDEFGHIJKL"]);
  const e = await connect(r, { name: "   " });
  assert.equal((await e.next("refused")).reason, "name");
  a.close(); b.close();
});

test("version mismatch refused", async () => {
  const { r, host } = await room(1);
  const x = await connect(r, { name: "Old", v: 2 });
  assert.equal((await x.next("refused")).reason, "version");
  host.close();
});

test("only host may change settings or start", async () => {
  const { host, others: [d] } = await room(2);
  host.box.length = 0;
  d.send({ t: "settings", track: 2, laps: 7, fill: 8 });
  d.send({ t: "start" });
  await sleep(300);
  assert.equal(host.box.filter((m) => m.t === "lobby" || m.t === "start").length, 0);
  host.send({ t: "settings", track: 2, laps: 7, fill: 8 });
  const l = await d.next("lobby");
  assert.deepEqual(l.settings, { track: 2, laps: 7, fill: 8 });
  host.close(); d.close();
});

test("start broadcasts grid", async () => {
  const { host, hw, others: [d] } = await room(2);
  host.send({ t: "settings", track: 1, laps: 3, fill: 4 });
  await d.next("lobby");
  host.send({ t: "start" });
  const s = await d.next("start");
  const now = Date.now();
  assert.equal(s.grid.length, 4);
  assert.deepEqual(s.grid.map((g) => g.car), [0, 1, 2, 3]);
  assert.equal(s.grid[0].pid, hw.pid);
  assert.equal(s.grid[1].pid, d.w.pid);
  assert.deepEqual(s.grid.slice(2).map((g) => [g.pid, g.name]), [[null, "CPU 1"], [null, "CPU 2"]]);
  assert.ok(s.start_at - now >= 2500, `start_at only ${s.start_at - now}ms ahead`);
  assert.ok(Number.isInteger(s.seed));
  assert.equal(s.track, 1); assert.equal(s.laps, 3);
  host.close(); d.close();
});

test("fill 8 with 9 players gives grid of 9", async () => {
  const { host, others } = await room(9);
  host.send({ t: "settings", track: 0, laps: 3, fill: 8 });
  await others[0].next("lobby");
  host.send({ t: "start" });
  assert.equal((await others[0].next("start")).grid.length, 9);
  host.close(); others.forEach((o) => o.close());
});

test("binary frames reach others not sender", async () => {
  const { host, others: [d, e] } = await room(3);
  host.ws.send(new Uint8Array([1, 2, 3]));
  assert.deepEqual([...(await d.next("binary")).data], [1, 2, 3]);
  assert.deepEqual([...(await e.next("binary")).data], [1, 2, 3]);
  await sleep(200);
  assert.equal(host.box.filter((m) => m.t === "binary").length, 0);
  host.close(); d.close(); e.close();
});

test("pong carries server time", async () => {
  const { host } = await room(1);
  host.send({ t: "ping", c: 5 });
  const p = await host.next("pong");
  assert.equal(p.c, 5);
  assert.ok(Math.abs(p.s - Date.now()) < 2000);
  host.close();
});

test("lobby grace keeps host", async () => {
  const { r, host, hw, others: [d] } = await room(2);
  host.close();
  let l = await d.next("lobby");
  assert.equal(l.players.find((p) => p.pid === hw.pid).connected, false);
  assert.equal(l.host, hw.pid);
  await sleep(700);
  const back = await connect(r, { name: "Asaf", pid: hw.pid, token: hw.token });
  const bw = await back.next("welcome");
  assert.equal(bw.pid, hw.pid);
  l = await d.next("lobby");
  const me = l.players.find((p) => p.pid === hw.pid);
  assert.equal(me.connected, true); assert.equal(me.order, 0); assert.equal(me.name, "Asaf");
  assert.equal(l.host, hw.pid);
  back.close();
  assert.equal((await d.next("dropped", 4000)).pid, hw.pid);
  assert.equal((await d.next("host", 1000)).pid, d.w.pid);
  d.close();
});

test("empty room survives grace", async () => {
  const { r, host } = await room(1);
  host.close();
  await sleep(600);
  const b = await connect(r, { name: "B" });
  await b.next("welcome");
  b.close();
  // B's own 1.5 s grace, then the empty room's 1.5 s.
  await sleep(4500);
  const c = await connect(r, { name: "C" });
  assert.equal((await c.next("refused")).reason, "no_room");
});

test("race grace drops after 500ms and moves host", async () => {
  const { host, hw, others: [d] } = await room(2);
  host.send({ t: "start" });
  await d.next("start");
  const t0 = Date.now();
  host.close();
  const dr = await d.next("dropped", 3000);
  assert.equal(dr.pid, hw.pid);
  assert.ok(Date.now() - t0 >= 450, "dropped too early");
  assert.equal((await d.next("host", 1000)).pid, d.w.pid);
  d.close();
});

test("late joiner waits", async () => {
  const { r, host, others: [d] } = await room(2);
  host.send({ t: "start" });
  const s = await d.next("start");
  const x = await connect(r, { name: "Late" });
  const xw = await x.next("welcome");
  assert.equal(xw.phase, "racing");
  assert.ok(!s.grid.some((g) => g.pid === xw.pid));
  host.close(); d.close(); x.close();
});

test("end returns to lobby with finishes", async () => {
  const { host, others: [d] } = await room(2);
  host.send({ t: "start" });
  await d.next("start");
  d.send({ t: "finish", car: 1, time: 33.0 });
  host.send({ t: "finish", car: 0, time: 31.5 });
  await sleep(200);
  d.box.length = 0;  // drop the race-start lobby update
  host.send({ t: "end" });
  const e = await d.next("ended");
  assert.deepEqual(e.finishes, [{ car: 0, time: 31.5 }, { car: 1, time: 33.0 }]);
  const l = await d.next("lobby");
  assert.equal(l.phase, "lobby");
  host.close(); d.close();
});

test("explicit leave drops immediately", async () => {
  const { host, others: [d] } = await room(2);
  d.send({ t: "leave" });
  const t0 = Date.now();
  await host.next("dropped", 1000);
  assert.ok(Date.now() - t0 < 900);
  host.close();
});

test("rejoin needs the secret token, which nobody else sees", async () => {
  const { r, host, hw, others: [d] } = await room(2);
  assert.equal(typeof hw.token, "string");
  assert.ok(hw.token.length >= 16);
  const l = await connect(r, { name: "Spy" });
  const lw = await l.next("welcome");
  assert.ok(lw.players.every((p) => !("token" in p)), "lobby shows no tokens");
  // Someone who knows the host's public id but not the token gets a new place.
  const thief = await connect(r, { name: "Thief", pid: hw.pid });
  const tw = await thief.next("welcome");
  assert.notEqual(tw.pid, hw.pid);
  await sleep(200);
  assert.equal(host.ws.readyState, WebSocket.OPEN, "real host not kicked");
  assert.equal(tw.host, hw.pid);
  host.close(); d.close(); l.close(); thief.close();
});

test("relay ends the race by itself after the first finish", async () => {
  const { host, others: [d] } = await room(2);
  host.send({ t: "start" });
  await d.next("start");
  d.send({ t: "finish", car: 1, time: 20.0 });
  // Nobody sends end (the host's game is gone): FINISH_END_MS is 4000 in tests.
  const e = await d.next("ended", 6000);
  assert.deepEqual(e.finishes, [{ car: 1, time: 20.0 }]);
  host.close(); d.close();
});

test("race ends when every player on the grid is gone", async () => {
  const { r, host, others: [d] } = await room(2);
  host.send({ t: "start" });
  await d.next("start");
  const late = await connect(r, { name: "Late" });
  await late.next("welcome");
  host.close(); d.close();
  const e = await late.next("ended", 3000);
  assert.deepEqual(e.finishes, []);
  const l = await late.latestLobby(300);
  assert.equal(l.phase, "lobby");
  assert.equal(l.players.length, 1);
  late.close();
});

test("a silent host hands over to a player who is still racing", async () => {
  const { host, hw, others: [d] } = await room(2);
  host.send({ t: "start" });
  const s = await d.next("start");
  // The host's game stops (tab hidden); the socket stays open. d keeps racing.
  const timer = setInterval(() => d.ws.send(new Uint8Array([1, 0, 0, 0, 0])), 100);
  const h = await d.next("host", s.start_at - Date.now() + 3000);
  clearInterval(timer);
  assert.equal(h.pid, d.w.pid);
  assert.notEqual(h.pid, hw.pid);
  host.close(); d.close();
});

test("oversized binary frames are not forwarded", async () => {
  const { host, others: [d] } = await room(2);
  host.ws.send(new Uint8Array(600));
  host.ws.send(new Uint8Array([7, 7]));
  const b = await d.next("binary");
  assert.deepEqual([...b.data], [7, 7]);
  host.close(); d.close();
});

test("a flooding socket is closed", async () => {
  const { host, others: [d] } = await room(2);
  for (let i = 0; i < 300; i++) host.ws.send(new Uint8Array([1]));
  await Promise.race([host.closed(), sleep(3000)]);
  assert.equal(host.ws.readyState, WebSocket.CLOSED);
  await sleep(200);
  assert.ok(d.box.filter((m) => m.t === "binary").length < 120, "most of the flood is not forwarded");
  d.close();
});

test("finish only for your own car (or the host's computer cars)", async () => {
  const { host, others: [d] } = await room(2);
  host.send({ t: "settings", fill: 4 });
  await d.next("lobby");
  host.send({ t: "start" });
  await d.next("start");
  d.send({ t: "finish", car: 0, time: 1.0 });     // someone else's car
  d.send({ t: "finish", car: 2, time: 2.0 });     // a computer car, but d isn't host
  d.send({ t: "finish", car: 99, time: 3.0 });    // no such car
  d.send({ t: "finish", car: 1, time: 1e12 });    // absurd time
  host.send({ t: "finish", car: 3, time: 40.0 }); // host reports a computer car
  d.send({ t: "finish", car: 1, time: 41.0 });
  await sleep(200);
  host.send({ t: "end" });
  const e = await d.next("ended");
  assert.deepEqual(e.finishes, [{ car: 3, time: 40.0 }, { car: 1, time: 41.0 }]);
  host.close(); d.close();
});

test("a socket that never says hello is closed", async () => {
  const r = code();
  const host = await connect(r, { create: true, name: "H" });
  await host.next("welcome");
  const idle = await connect(r, { hello: false });
  await Promise.race([idle.closed(), sleep(3000)]);
  // The relay sent its close (CLOSING here, or fully CLOSED).
  assert.ok(idle.ws.readyState >= WebSocket.CLOSING, `still open (${idle.ws.readyState})`);
  host.close();
});
