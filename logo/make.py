#!/usr/bin/env python3
"""Make the icons of the Windows app, the macOS app and the bar. Needs rsvg-convert and ImageMagick."""
import pathlib
import struct
import subprocess

ROOT = pathlib.Path(__file__).parent.parent
APP = (ROOT / "logo/app-icon.svg").read_text()
MARK = (ROOT / "web/icon.svg").read_text()
FULL = APP.replace('viewBox="0 0 1024 1024"', 'viewBox="100 100 824 824"')  # Windows wants no margins


def png(svg, size):
    return subprocess.run(["rsvg-convert", "-w", str(size), "-h", str(size)], input=svg.encode(), capture_output=True, check=True).stdout


# The tile would leave too little of the h at small sizes.
pictures = [(size, png(MARK if size <= 32 else FULL, size)) for size in (16, 20, 24, 32, 48, 64, 256)]
head, body = struct.pack("<3H", 0, 1, len(pictures)), b""
for size, data in pictures:
    head += struct.pack("<4B2H2I", size % 256, size % 256, 0, 0, 1, 32, len(data), 6 + 16 * len(pictures) + len(body))
    body += data
(ROOT / "clients/windows/hyprbeam.ico").write_bytes(head + body)

names = {"icp4": 16, "icp5": 32, "ic07": 128, "ic08": 256, "ic09": 512, "ic10": 1024, "ic11": 32, "ic12": 64, "ic13": 256, "ic14": 512}
parts = b"".join(name.encode() + struct.pack(">I", 8 + len(data)) + data for name, size in names.items() for data in [png(APP, size)])
(ROOT / "clients/macos/hyprbeam.icns").write_bytes(b"icns" + struct.pack(">I", 8 + len(parts)) + parts)

# What src/tray.rs hands to the bar: bare pixels, 64 on each side, with alpha first.
rgba = subprocess.run(["magick", "png:-", "-depth", "8", "rgba:-"], input=png(MARK, 64), capture_output=True, check=True).stdout
(ROOT / "logo/tray.argb").write_bytes(b"".join(rgba[i + 3 : i + 4] + rgba[i : i + 3] for i in range(0, len(rgba), 4)))
