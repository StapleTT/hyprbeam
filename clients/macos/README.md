# hyprbeam for macOS

Native client: VideoToolbox decodes the stream and Metal draws it. It needs an Apple silicon Mac with macOS 26 or
later, and Xcode or its Command Line Tools to build. The tests need Xcode.

```sh
./build.sh            # makes build/hyprbeam.app
swift test            # runs the unit tests
```

It connects to [hyprbeam](../../README.md) on a computer with Hyprland.

## Hosts and pairing

The home page lists your saved hosts, and hosts on the local network by themselves. Add others by address with the plus
button, such as a Tailscale address; the port is 48100 unless you add another one. Control-click a host to rename, move,
remove or pair it again, to open its dashboard, to connect to it whenever the app starts (unless you hold Option), or to give it a
display, scaling, bitrate, fullscreen and sound setting of its own. It can also get another address without a new pairing.

Click a host with a lock to pair. The host shows a code of six digits, in a notification and in hyprbeam's terminal. Enter
it on the Mac. The dashboard of the host lists the Mac from then on, and can remove it, which also ends its stream.

A host that sleeps has a power button, which wakes it if both are in the same network, and connects once it answers within a
minute. Control-click the host to only wake it. The button shows up after the first stream; the host has to be
[set up for it](../../README.md#waking-the-computer).

The app remembers the host's certificate from the pairing and refuses to connect if it later changes. Whoever sits
between the Mac and the host during the pairing could pretend to be the host, so pair in a network that you trust.

## Settings

Command-comma opens them. The display and the bitrate apply from the next connection, the rest at once or when a stream starts.

- Stream: auto fullscreen, a virtual display that fits the window or the host's own monitor as it is, window scaling for a virtual
  display, an upper limit for the bitrate, sound and its volume. What a host has of its own comes first.
- Input: which keys of the host Command, Option and Control are, shortcuts that stay on the Mac, speed and direction of
  scrolling, and the speed and acceleration of the mouse in games.
- App: shared clipboard, keeping the display on, where screenshots go, a warning about a slow connection, statistics, and an item in
  the menu bar.

What the host does when a stream ends, such as locking, is set in its dashboard.

## Links

`hyprbeam://connect/NAME` connects to a host, and `hyprbeam://wake/NAME` only wakes it. NAME is its name or address on the home page;
"Copy Link" in its menu makes one. In Shortcuts, the action "Open URLs" takes them. They only reach hosts that are already paired.
The Dock menu connects as well.

## Keyboard and mouse

The stream window sends the keyboard and mouse to the host while it is in front. Command acts as Super,
unless the settings say otherwise.

- Control-Option-Shift-R gives the keyboard back to the Mac, or takes it again. Clicking the picture also takes it.
- Control-Option-Shift-F enters or leaves fullscreen, which has the least delay.
- Control-Option-Shift-S shows or hides the statistics.
- Control-Option-Shift-M turns the sound on or off. It stays that way for the next stream.
- Control-Option-Shift-P turns the window into a small one above all others, only to watch, or back. Drag it anywhere; a double click
  also goes back. The host's screen keeps its size meanwhile.
- Control-Option-Shift-C takes a screenshot in the size of the stream.
- Control-Option-Shift with = or - makes everything on a virtual display larger or smaller.
- Control-Option-Shift-Q disconnects and returns to the home page, which is hidden during a stream.

A window opens where the last one of that host was. A virtual screen on the host follows its size. The stream has as many pictures per second as the Mac's screen
can show, up to 120. When the connection drops, the last picture stays up while
the app tries to reconnect for two minutes. Time asleep does not count, so the stream also comes back after the lid was
closed. After that, the home page offers to reconnect, or to wake the host. The app does not take the stream back from another device.

macOS keeps shortcuts such as Command-Tab and Command-Space for itself until you allow hyprbeam under System
Settings > Privacy & Security > Accessibility. The app asks for that when it starts, once for each build, and the home page has a button
for it while it is missing. The permission belongs to the app's signature. Without `SIGN_ID`, each build has a new signature and needs
the permission again; the app removes the entry of the earlier one before it asks.

When an app on the host holds the pointer, as 3D games do, the Mac's pointer disappears and the app gets how far the mouse
moves. That starts and ends by itself; Control-Option-Shift-R gets the mouse back at any time.

The Mac's own cursors are the only ones shown, and change with the one the host would show.

## Sound and clipboard

The host's sound plays on the Mac's current output, about 40 ms behind. The delay grows by itself on a network that
needs it.

Copied text goes both ways, up to 1 MB. Text copied on the Mac is sent when the stream window comes to the front. Entries
that a password manager marks as concealed stay on the Mac. macOS may ask whether hyprbeam may paste from other apps;
allow it under System Settings > Privacy & Security to stop the question.

Not there yet: HEVC, AV1, HDR, and gamepads.

## Development

`HyprbeamCore` has everything that needs no window, with its unit tests. `Hyprbeam` is the app. It speaks the host's own
protocol (`src/server.rs`), WebTransport over HTTP/3, on the QUIC of macOS (`Transport.swift`).

The tests of the network need a small host, which is built with Rust. Without it they are skipped:

```sh
cargo build --manifest-path Tests/host/Cargo.toml
HYPRBEAM_TEST_HOST_PROGRAM=Tests/host/target/debug/test-host swift test
```

Measurements go to the system log once a second:

```sh
/usr/bin/log stream --predicate 'subsystem == "io.github.staplett.hyprbeam.client"'
```

A debug build (`CONFIG=debug ./build.sh`) with `HYPRBEAM_TEST_HOST` set to an address connects without clicks, and keeps its
hosts, settings and clipboard apart from yours. To pair, it reads the code from the file that `HYPRBEAM_TEST_CODE` names,
two seconds after it asked for one.
