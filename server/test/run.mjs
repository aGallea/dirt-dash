// Starts a local relay with short grace periods, then runs the server tests
// (default) or the command given with --with "<cmd>", and stops the relay.
import { spawn } from "node:child_process";
import { setTimeout as sleep } from "node:timers/promises";

const PORT = 8788;
const withIdx = process.argv.indexOf("--with");
const cmd = withIdx >= 0 ? process.argv[withIdx + 1] : "node --test --test-timeout=15000 --test-force-exit test/*.test.mjs";

const dev = spawn("npx", ["wrangler", "dev", "--port", String(PORT),
  "--var", "LOBBY_GRACE_MS:1500", "--var", "EMPTY_ROOM_MS:1500", "--var", "RACE_GRACE_MS:500",
  "--var", "FINISH_END_MS:4000", "--var", "HOST_SILENT_MS:1000", "--var", "JOIN_TIMEOUT_MS:1000"],
  { stdio: ["ignore", "pipe", "pipe"], detached: true });
let log = "";
dev.stdout.on("data", (d) => (log += d));
dev.stderr.on("data", (d) => (log += d));

const stop = () => { try { process.kill(-dev.pid, "SIGTERM"); } catch {} };
process.on("exit", stop);

let up = false;
for (let i = 0; i < 120 && !up && !/\[ERROR\]/.test(log); i++) {
  try {
    await fetch(`http://localhost:${PORT}/`, { signal: AbortSignal.timeout(1000) });
    up = true;
  } catch { await sleep(500); }
}
if (!up) { console.error("relay did not start:\n" + log); process.exit(1); }

const child = spawn(cmd, { shell: true, stdio: "inherit", detached: true, env: { ...process.env, RELAY: `ws://localhost:${PORT}` } });
// A game that fails to load never exits by itself: give up after 3 minutes.
const limit = setTimeout(() => {
  console.error("run.mjs: command timed out");
  try { process.kill(-child.pid, "SIGKILL"); } catch {}
  stop();
  process.exit(1);
}, 180000);
child.on("exit", (code) => { clearTimeout(limit); stop(); process.exit(code ?? 1); });
