// What can be set for this device alone, which its browser keeps. src/settings.rs has what is set for the computer.
const KEY = "hyprbeam-settings";
// Until December 2026 hyprbeam was called skylight. What a browser kept then moves along, so that it stays paired.
try {
  for (const old of ["skylight", "skylight-settings"]) {
    const kept = localStorage.getItem(old);
    if (kept !== null) localStorage.setItem(old.replace("skylight", "hyprbeam"), kept);
    localStorage.removeItem(old);
  }
} catch {} // a browser that keeps nothing
const USUAL = {
  fullscreen: true, // go there by itself
  sound: true,
  clipboard: true, // shared with the computer
  mirror: 0, // 1 for the computer's own screen instead of a virtual one
  scale: 0, // of text and windows on the virtual screen; 0 for that of this device
  most: 0, // megabits per second; 0 for what the host finds best
  stats: true, // shown over the picture
};

function read() {
  try {
    return JSON.parse(localStorage.getItem(KEY)) ?? {};
  } catch {
    return {};
  }
}

export const settings = { ...USUAL, ...read() };

export function set(name, value) {
  settings[name] = value;
  localStorage.setItem(KEY, JSON.stringify(settings));
}
