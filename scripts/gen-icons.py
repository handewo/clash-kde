#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
"""Rasterizes the SVG masters in assets/icons/ into PNG icon sizes.

    python3 scripts/gen-icons.py

Reads `assets/icons/clash-kde.svg` (application sizes 16..256) and
`assets/icons/tray.svg` (StatusNotifierItem 22/44 px). Uses `rsvg-convert`
when installed, falling back to headless Chromium with transparent background,
then downsamples cleanly with Lanczos filtering.
"""

import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image

ICONS_DIR = Path(__file__).resolve().parent.parent / "assets" / "icons"
MASTER_PX = 512


def render_svg_to_rgba(svg_path: Path, size: int) -> Image.Image:
    with tempfile.TemporaryDirectory(prefix="clash-kde-icons-") as tmp:
        out_png = Path(tmp) / "master.png"
        if shutil.which("rsvg-convert"):
            subprocess.run(
                ["rsvg-convert", "-w", str(size), "-h", str(size), "-o", str(out_png), str(svg_path)],
                check=True,
            )
            return Image.open(out_png).convert("RGBA")

        browser = shutil.which("chromium") or shutil.which("google-chrome")
        if not browser:
            raise RuntimeError("Need either rsvg-convert or chromium/google-chrome to rasterize SVGs")

        html_path = Path(tmp) / "render.html"
        profile_dir = Path(tmp) / "profile"
        html_path.write_text(
            "<!doctype html><html><head><style>"
            "html,body{margin:0;padding:0;background:transparent;overflow:hidden}"
            f"img{{display:block;width:{size}px;height:{size}px}}"
            f"</style></head><body><img src=\"file://{svg_path.resolve()}\"></body></html>",
            encoding="utf-8",
        )
        subprocess.run(
            [
                browser,
                "--headless",
                "--no-sandbox",
                "--disable-gpu",
                "--no-first-run",
                f"--user-data-dir={profile_dir}",
                "--hide-scrollbars",
                "--default-background-color=00000000",
                "--force-device-scale-factor=1",
                f"--window-size={size},{size}",
                f"--screenshot={out_png}",
                f"file://{html_path}",
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        image = Image.open(out_png).convert("RGBA")
        if image.getpixel((0, 0))[3] != 0:
            raise RuntimeError(f"Expected transparent corner in rasterized {svg_path.name}")
        return image


def main() -> None:
    specs = (
        ("clash-kde", ICONS_DIR / "clash-kde.svg", (16, 22, 32, 48, 64, 128, 256)),
        ("tray", ICONS_DIR / "tray.svg", (22, 44)),
    )
    for prefix, svg_path, sizes in specs:
        master = render_svg_to_rgba(svg_path, MASTER_PX)
        for size in sizes:
            target = ICONS_DIR / f"{prefix}-{size}.png"
            resized = master.resize((size, size), Image.Resampling.LANCZOS)
            resized.save(target, optimize=True)
            print(target.relative_to(ICONS_DIR.parent.parent))


if __name__ == "__main__":
    main()
