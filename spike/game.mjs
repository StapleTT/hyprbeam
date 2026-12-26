#!/usr/bin/env node
// Whether a game that holds the pointer gets every movement of the viewer's mouse. Under Xwayland, as with Proton, the
// pointer behaves differently. Needs SDL 3.
// usage: [DRIVER=x11] [PORT=48151] hidden.sh game.mjs
import { spawn, execFileSync } from "node:child_process";
import { copyFileSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { startBrowser, wait } from "./drive.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const folder = process.env.XDG_RUNTIME_DIR;
if (!folder.startsWith("/tmp/beam-")) throw new Error("run this with hidden.sh, or it takes your mouse");
const { DRIVER = "wayland", PORT = "48151" } = process.env;

execFileSync("hyprctl", ["output", "create", "headless", "GAME"]);
await wait(300);
execFileSync("hyprctl", ["eval", 'hl.dispatch(hl.dsp.focus({ monitor = "GAME" }))']);
// Hyprland starts it, which knows its own X server. Without a network it cannot reach that of the real desktop, which listens
// under the same name.
copyFileSync(join(here, "game.py"), join(folder, "game.py"));
execFileSync("hyprctl", ["eval", `hl.exec_cmd("unshare -rn env SDL_VIDEODRIVER=${DRIVER} python3 ${folder}/game.py 25 >${folder}/game.txt 2>&1")`]);
const host = spawn(join(here, "../target/release/hyprbeam"), ["serve", "GAME", `127.0.0.1:${PORT}`], { stdio: "ignore" });
await wait(1500);

let failed = 0;
const browser = await startBrowser();
try {
  await browser.open(`https://127.0.0.1:${PORT}/`);
  await wait(3500);
  // A page without a window gets no real lock, and it is the host that counts here.
  await browser.evaluate(`(() => { const s = document.getElementById("stage"); let lock = null;
    Object.defineProperty(document, "pointerLockElement", { get: () => lock });
    s.requestPointerLock = async () => { lock = s; };
    document.exitPointerLock = () => { lock = null; };
    press = () => ["keydown", "keyup"].forEach((t) => s.dispatchEvent(new KeyboardEvent(t, { code: "KeyG", key: "g" })));
    // In circles, as nobody sees that the pointer is at an edge. Returns how far it was pushed.
    circle = async (steps) => { const sum = [0, 0];
      for (let i = 0; i < steps; i++) { const [x, y] = [Math.cos, Math.sin].map((f) => Math.round(25 * f(i / 5)) + 1);
        if (lock) { sum[0] += x; sum[1] += y; }
        s.dispatchEvent(new PointerEvent("pointermove", { clientX: 700 + 200 * Math.sin(i / 5), clientY: 500 + 150 * Math.cos(i / 5), movementX: x, movementY: y }));
        await new Promise((r) => setTimeout(r, 16)); }
      return [!!lock, ...sum]; }; })()`);
  const step = async (what, want) => {
    const viewer = (await browser.evaluate("circle(60)")).join(" ");
    await wait(300);
    const game = readFileSync(join(folder, "game.txt"), "utf8").trim().split("\n").at(-1);
    const ok = want(viewer, game);
    if (!ok) failed++;
    console.log(`${ok ? "ok    " : "FAILED"} ${what}${ok ? "" : `: the viewer says ${viewer}, the game ${game}`}`);
  };
  const isFree = (viewer, game) => viewer.startsWith("false") && game.startsWith("free");
  await step("nobody holds the mouse at first", isFree);
  await browser.evaluate("press()");
  await wait(300);
  await step(`a game on ${DRIVER} takes it, and gets every movement`, (viewer, game) => viewer.startsWith("true") && viewer.slice(5) === game.slice(5));
  await browser.evaluate("press()");
  await wait(300);
  await step("and gives it back", isFree);
} finally {
  host.kill();
  await browser.close();
}
console.log(failed ? `${failed} failed` : "all passed");
process.exit(failed ? 1 : 0);
