#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
"""Generates the placeholder icons under assets/icons/.

The artwork is deliberately simple and is meant to be replaced by a real icon
before a release. Run from the repository root:

    python3 scripts/gen-placeholder-icons.py

Tray icons are PNGs because the StatusNotifierItem API carries raw pixels.
"""

from pathlib import Path

from PIL import Image, ImageDraw

OUTPUT = Path("assets/icons")

# Breeze blue, the accent colour of the default Plasma theme.
BACKGROUND = (61, 174, 233, 255)
FOREGROUND = (255, 255, 255, 255)

SUPERSAMPLING = 16


def arrow(draw: ImageDraw.ImageDraw, start: float, end: float, y: float, unit: float) -> None:
    """Draws a horizontal arrow from x=start to x=end at height y."""
    stroke = unit * 0.085
    head = unit * 0.17
    direction = 1 if end > start else -1
    tip = end
    base = end - direction * head
    draw.line((start, y, base, y), fill=FOREGROUND, width=round(stroke))
    draw.polygon(
        [
            (tip, y),
            (base, y - head * 0.62),
            (base, y + head * 0.62),
        ],
        fill=FOREGROUND,
    )


def render(size: int) -> Image.Image:
    """A rounded square with two opposing arrows."""
    unit = size * SUPERSAMPLING
    image = Image.new("RGBA", (unit, unit), (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    inset = unit * 0.01
    draw.rounded_rectangle(
        (inset, inset, unit - 1 - inset, unit - 1 - inset),
        radius=unit * 0.21,
        fill=BACKGROUND,
    )
    left, right = unit * 0.23, unit * 0.77
    arrow(draw, left + unit * 0.06, right, unit * 0.375, unit)
    arrow(draw, right - unit * 0.06, left, unit * 0.625, unit)
    return image.resize((size, size), Image.LANCZOS)


def main() -> None:
    OUTPUT.mkdir(parents=True, exist_ok=True)
    # Tray: 22 px and its 2x variant. Application: the sizes a .desktop icon uses.
    for name, sizes in (
        ("tray", (22, 44)),
        ("clash-kde", (16, 22, 32, 48, 64, 128, 256)),
    ):
        for size in sizes:
            path = OUTPUT / f"{name}-{size}.png"
            render(size).save(path, optimize=True)
            print(path)


if __name__ == "__main__":
    main()
