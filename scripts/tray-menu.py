#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
"""Prints the layout of a DBusMenu from the JSON that `busctl --json=short` emits.

    busctl --user call --json=short SERVICE /MenuBar \
        com.canonical.dbusmenu GetLayout -- iias 0 -1 0 | scripts/tray-menu.py

One line per item, indented by its depth. `type` is what the host shows:
`standard`, `separator`, `checkbox` (one that can be ticked on its own) or
`radio` (one of a group where exactly one is chosen); those two carry their
`state`, `on` or `off`.

With a label as the argument, prints only the id of the item with that label.

With `--icons`, prints one line per entry at every depth: its label, depth
(1 for the main menu), `icon-name` and `icon-data`, separated by ASCII 31. The
data is told as `WIDTHxHEIGHT #rrggbb` when it is a PNG of one colour, else by
what is wrong with it; the label and both are empty for a line between
entries. The separator is not a space to a shell, so an empty first field
stays empty when a script reads the line.
"""

import json
import struct
import sys
import zlib

STATES = {1: "on", 0: "off"}


def describe(attributes):
    """(type, state) as the host shows the item."""
    kind = attributes.get("type", "")
    if kind == "separator":
        return "separator", ""
    toggle = attributes.get("toggle-type", "")
    if toggle in ("radio", "checkmark"):
        return ("radio" if toggle == "radio" else "checkbox"), STATES.get(attributes.get("toggle-state"), "")
    return "standard", ""


def walk(node, depth, out):
    identifier, properties, children = node
    attributes = {key: value["data"] for key, value in properties.items()}
    kind, state = describe(attributes)
    label = attributes.get("label", "")
    enabled = attributes.get("enabled", True)
    out.append((identifier, kind, state, label, enabled, depth))
    for child in children:
        walk(child["data"], depth + 1, out)


def property_of(document, wanted: int, name: str):
    """The property `name` of the item with this id, as a tray host reads it; `None` where it has none."""
    found = []

    def visit(node) -> None:
        identifier, properties, children = node
        if identifier == wanted:
            found.append(properties.get(name, {}).get("data"))
        for child in children:
            visit(child["data"])

    visit(document["data"][1])
    return found[0] if found else None


def picture(data):
    """What an entry's `icon-data` holds, as a tray host draws it: `(width, height, colour)`, the colour
    as `#rrggbb` when every visible pixel is of one colour; else a string saying what is wrong with it."""
    if not isinstance(data, list) or data[:8] != [137, 80, 78, 71, 13, 10, 26, 10]:
        return "data that is not a PNG"
    raw = bytes(data)
    at, width, height, depth, colour, interlace, idat = 8, 0, 0, 0, 0, 0, b""
    while at + 12 <= len(raw):
        length, kind = struct.unpack(">I4s", raw[at:at + 8])
        body = raw[at + 8:at + 8 + length]
        if kind == b"IHDR":
            width, height, depth, colour, _, _, interlace = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat += body
        at += 12 + length
    if depth != 8 or colour not in (2, 6) or interlace != 0:
        return f"{width}x{height} in a form this reader does not decode"
    bpp = 4 if colour == 6 else 3
    stride = width * bpp
    try:
        rows = zlib.decompress(idat)
    except zlib.error as error:
        return f"data that does not decompress ({error})"
    previous = bytearray(stride)
    inks = set()
    visible = 0
    for y in range(height):
        start = y * (stride + 1)
        kind = rows[start]
        line = bytearray(rows[start + 1:start + 1 + stride])
        for i in range(stride):
            a = line[i - bpp] if i >= bpp else 0
            b = previous[i]
            c = previous[i - bpp] if i >= bpp else 0
            if kind == 1:
                line[i] = (line[i] + a) & 255
            elif kind == 2:
                line[i] = (line[i] + b) & 255
            elif kind == 3:
                line[i] = (line[i] + (a + b) // 2) & 255
            elif kind == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
            elif kind != 0:
                return "a line filter this reader does not know"
        for x in range(width):
            if bpp == 3 or line[x * bpp + 3] > 0:
                visible += 1
                inks.add(bytes(line[x * bpp:x * bpp + 3]))
        previous = line
    if not visible:
        return f"{width}x{height} with nothing drawn"
    if len(inks) != 1:
        return f"{width}x{height} in {len(inks)} colours"
    return width, height, "#" + inks.pop().hex()

def described(data) -> str:
    """The image data of an entry as the line tells it: empty where there is none."""
    if data is None:
        return ""
    got = picture(data)
    return f"{got[0]}x{got[1]} {got[2]}" if isinstance(got, tuple) else got


def main() -> None:
    document = json.load(sys.stdin)
    items = []
    walk(document["data"][1], 0, items)

    if sys.argv[1:] == ["--icons"]:
        # The reader skips the menu's root item, which carries the entries.
        for identifier, kind, state, label, enabled, depth in items[1:]:
            print("\x1f".join((label, str(depth), property_of(document, identifier, "icon-name") or "",
                                described(property_of(document, identifier, "icon-data")))))
        return

    if len(sys.argv) > 1:
        wanted = sys.argv[1]
        matches = [identifier for identifier, _, _, label, _, _ in items if label == wanted]
        if len(matches) != 1:
            sys.exit(f"expected exactly one menu item labelled {wanted!r}, found {len(matches)}")
        print(matches[0])
        return

    for identifier, kind, state, label, enabled, depth in items:
        indent = "  " * depth
        print(f"{indent}id={identifier} type={kind} state={state} label={label!r} enabled={enabled}")


if __name__ == "__main__":
    main()
