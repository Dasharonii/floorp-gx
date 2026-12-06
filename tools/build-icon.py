#!/usr/bin/env python3
"""Rebuild chrome/icons/Floorp-GX-favicon.ico from the 1024x1024 master artwork.

The master file is chrome/icons/floorp-gx-1024.png (1024x1024 RGBA, the Floorp
"F" hexagon in the GX accent colour). Floorp's own browser-icon picker works with
1024x1024 PNGs, and the Windows shortcut icon is the same artwork packed into a
multi-size .ico.

Usage:
    python tools/build-icon.py
    python tools/build-icon.py --source path/to/master.png --output path/to/icon.ico
"""

from __future__ import annotations

import argparse
import pathlib
import sys

try:
    from PIL import Image
except ImportError:  # pragma: no cover
    sys.exit("Pillow is required:  python -m pip install pillow")

SIZES = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]
REPO = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_SOURCE = REPO / "chrome" / "icons" / "floorp-gx-1024.png"
DEFAULT_OUTPUT = REPO / "chrome" / "icons" / "Floorp-GX-favicon.ico"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=pathlib.Path, default=DEFAULT_SOURCE)
    parser.add_argument("--output", type=pathlib.Path, default=DEFAULT_OUTPUT)
    args = parser.parse_args()

    if not args.source.is_file():
        sys.exit(f"source not found: {args.source}")

    image = Image.open(args.source).convert("RGBA")
    if image.size != (1024, 1024):
        sys.exit(f"the master artwork has to be 1024x1024, this one is {image.size[0]}x{image.size[1]}")

    args.output.parent.mkdir(parents=True, exist_ok=True)
    image.save(args.output, format="ICO", sizes=SIZES)

    print(f"{args.source.name} -> {args.output.name} ({args.output.stat().st_size} bytes)")
    print("sizes: " + ", ".join(f"{w}x{h}" for w, h in SIZES))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
