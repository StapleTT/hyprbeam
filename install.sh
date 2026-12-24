#!/bin/sh
# Builds hyprbeam and starts it now and at every login. Run it again to update.
set -eu
cd "$(dirname "$0")"
units=${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user data=${XDG_DATA_HOME:-$HOME/.local/share}
cargo install --locked --path . --root "$HOME/.local/lib/hyprbeam"
# Until December 2026 it was called skylight. Its files move along, so that nothing has to be paired again.
if [ -e "$units/skylight-host.service" ]; then
  systemctl --user disable --now skylight-host
  rm "$units/skylight-host.service"
  if [ -e "$data/skylight/devices.json" ] && [ ! -e "$data/hyprbeam" ]; then mv "$data/skylight" "$data/hyprbeam"; fi
  cargo uninstall --root "$HOME/.local/lib/skylight" skylight
fi
install -Dm644 hyprbeam.service "$units/hyprbeam.service"
systemctl --user daemon-reload
systemctl --user enable hyprbeam
systemctl --user restart hyprbeam
