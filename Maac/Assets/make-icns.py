#!/usr/bin/env python3
"""Package the PNG icon sizes into an ICNS file without changing their pixels."""

from pathlib import Path
import struct
import sys


iconset = Path(sys.argv[1])
destination = Path(sys.argv[2])
entries = (
    ("icp4", "icon_16x16.png"),
    ("icp5", "icon_32x32.png"),
    ("icp6", "icon_32x32@2x.png"),
    ("ic07", "icon_128x128.png"),
    ("ic08", "icon_256x256.png"),
    ("ic09", "icon_512x512.png"),
    ("ic10", "icon_512x512@2x.png"),
)

chunks = []
for kind, filename in entries:
    png = (iconset / filename).read_bytes()
    chunks.append(kind.encode("ascii") + struct.pack(">I", len(png) + 8) + png)

payload = b"".join(chunks)
destination.write_bytes(b"icns" + struct.pack(">I", len(payload) + 8) + payload)
