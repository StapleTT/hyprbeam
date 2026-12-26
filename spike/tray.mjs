#!/usr/bin/env node
// The item in the bar, as Quickshell shows it: what it says, what it opens, and that it ends hyprbeam.
// usage: hidden.sh tray.mjs [PICTURE OF THE BAR]
import { execFileSync, spawn } from "node:child_process";
import { copyFileSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { startBrowser, wait } from "./drive.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const folder = process.env.XDG_RUNTIME_DIR;
if (!folder.startsWith("/tmp/beam-")) throw new Error("run this with hidden.sh, or the item appears in your bar");
const port = 48136;
// A session bus of its own, which starts no programs.
const bus = join(folder, "bus");
writeFileSync(join(folder, "bus.conf"), `<busconfig><type>session</type><listen>unix:path=${bus}</listen>
<policy context="default"><allow send_destination="*" eavesdrop="true"/><allow eavesdrop="true"/><allow own="*"/></policy></busconfig>`);
process.env.DBUS_SESSION_BUS_ADDRESS = `unix:path=${bus}`;
writeFileSync(join(folder, "bin/xdg-open"), `#!/bin/sh\necho "$1" >>${folder}/opened\n`, { mode: 0o755 });
const opened = () => (existsSync(join(folder, "opened")) ? readFileSync(join(folder, "opened"), "utf8").trim().split("\n") : []);

const qml = join(here, "tray.qml");
const ipc = (...args) => execFileSync("qs", ["-p", qml, "ipc", "call", "tray", ...args], { timeout: 5000, stdio: ["ignore", "pipe", "ignore"] }).toString().trim();
const look = () => { try { return JSON.parse(ipc("look")); } catch { return null; } };
let failed = 0;
const until = async (what, limit, done) => {
  for (const end = performance.now() + limit; performance.now() < end; await wait(100)) if (await done()) return console.log("ok    ", what);
  failed++;
  console.log("FAILED", what, "- the bar shows:", JSON.stringify(look()));
};
const says = (state, ...entries) => () => JSON.stringify(look()) === JSON.stringify({ title: "hyprbeam", tip: `hyprbeam: ${state}`, icon: true, entries });
const isIdle = says("Nobody is watching", "Open dashboard", "Stop hyprbeam");

const started = [];
const start = (command, ...args) => (started.push(spawn(command, args, { stdio: "ignore" })), started.at(-1));
let browser;
try {
  start("dbus-daemon", "--nofork", `--config-file=${join(folder, "bus.conf")}`);
  await wait(300);
  execFileSync("hyprctl", ["output", "create", "headless", "TRAY"]);
  const host = start(join(here, "../target/release/hyprbeam"), "serve", "TRAY", `127.0.0.1:${port}`);
  await wait(1000); // at login, the bar may come later
  let bar = start("qs", "-p", qml);
  await until("the item appears in a bar that starts later", 8000, isIdle);
  if (process.argv[2]) {
    await wait(300);
    execFileSync("grim", ["-g", "0,0 40x40", join(folder, "bar.png")]);
    copyFileSync(join(folder, "bar.png"), process.argv[2]);
  }
  ipc("click");
  ipc("choose", "Open dashboard");
  await until("a click and the menu open the dashboard", 2000, () => opened().join() === Array(2).fill(`https://127.0.0.1:${port}/`).join());

  const name = JSON.parse(readFileSync(join(here, "devices.json"), "utf8"))[0].name;
  browser = await startBrowser();
  await browser.open(`https://127.0.0.1:${port}/`);
  await until("it names who watches, who cannot stop it", 8000, says(`${name} is watching`, `${name} is watching (off)`, "-", "Open dashboard"));
  await browser.open("about:blank");
  await until("and says when they left", 12000, isIdle);

  bar.kill();
  await wait(500);
  bar = start("qs", "-p", qml);
  await until("it is back after the bar started again", 8000, isIdle);
  ipc("choose", "Stop hyprbeam");
  await until("the menu stops hyprbeam, in a way that systemd takes for intended", 2000, () => host.signalCode === "SIGTERM");
  await until("and the item is gone", 3000, () => look() === null);
} catch (error) {
  failed++;
  console.log("FAILED", error.stack);
} finally {
  await browser?.close();
  for (const process of started) process.kill();
}
console.log(failed ? `${failed} failed` : "all passed");
process.exit(failed ? 1 : 0);
