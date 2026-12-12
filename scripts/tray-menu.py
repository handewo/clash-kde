#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
"""Prints the layout of a DBusMenu from the JSON that `busctl --json=short` emits.

    busctl --user call --json=short SERVICE /MenuBar \
        com.canonical.dbusmenu GetLayout -- iias 0 -1 0 | scripts/tray-menu.py

With a label as the argument, prints only the id of the item with that label.
"""

import json
import sys


def walk(node, depth, out):
    identifier, properties, children = node
    attributes = {key: value["data"] for key, value in properties.items()}
    kind = attributes.get("type", "standard")
    label = attributes.get("label", "")
    enabled = attributes.get("enabled", True)
    out.append((identifier, kind, label, enabled, depth))
    for child in children:
        walk(child["data"], depth + 1, out)


def main() -> None:
    document = json.load(sys.stdin)
    items = []
    walk(document["data"][1], 0, items)

    if len(sys.argv) > 1:
        wanted = sys.argv[1]
        matches = [identifier for identifier, _, label, _, _ in items if label == wanted]
        if len(matches) != 1:
            sys.exit(f"expected exactly one menu item labelled {wanted!r}, found {len(matches)}")
        print(matches[0])
        return

    for identifier, kind, label, enabled, depth in items:
        indent = "  " * depth
        print(f"{indent}id={identifier} type={kind} label={label!r} enabled={enabled}")


if __name__ == "__main__":
    main()
