#!/bin/sh
# Build hyprbeam.app into build/. Set CONFIG=debug for a debug build and SIGN_ID to a signing identity.
set -e
cd "$(dirname "$0")"
CONFIG=${CONFIG:-release}
swift build -c "$CONFIG"
APP=build/hyprbeam.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/"
cp hyprbeam.icns "$APP/Contents/Resources/"
cp "$(swift build -c "$CONFIG" --show-bin-path)/Hyprbeam" "$APP/Contents/MacOS/"
codesign --force --sign "${SIGN_ID:--}" "$APP"
echo "$APP"
