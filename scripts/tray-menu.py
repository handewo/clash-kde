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

With `--icons`, prints one line per entry at every depth, its label, depth
(1 for the main menu) and `icon-name`, separated by ASCII 31: the label and
the icon are empty for a line between entries. The separator is not a space
to a shell, so an empty first field stays empty when a script reads the line.
"""

import json
import sys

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


def icon_of(document, wanted: int) -> str:
    """The `icon-name` of the item with this id, as a tray host reads it."""
    found = []

    def visit(node) -> None:
        identifier, properties, children = node
        if identifier == wanted:
            found.append(properties.get("icon-name", {}).get("data", ""))
        for child in children:
            visit(child["data"])

    visit(document["data"][1])
    return str(found[0]) if found else ""


def main() -> None:
    document = json.load(sys.stdin)
    items = []
    walk(document["data"][1], 0, items)

    if sys.argv[1:] == ["--icons"]:
        # The reader skips the menu's root item, which carries the entries.
        for identifier, kind, state, label, enabled, depth in items[1:]:
            print("\x1f".join((label, str(depth), icon_of(document, identifier))))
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
