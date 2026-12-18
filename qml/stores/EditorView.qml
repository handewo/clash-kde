// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtCore
import QtQuick

/**
 * What the user chose for the editor dialog and expects to find again: whether
 * it takes the whole window or has a size of its own.
 *
 * One object for the whole application. The Profiles page, which holds the
 * dialog, is built anew on every visit, and the new one's dialog must find the
 * choice at once: with a Settings object of its own, it would miss what the
 * previous one had not written out yet.
 */
QtObject {
    id: store

    // A QtObject has no children of its own, so this is a property.
    readonly property Settings stored: Settings {
        category: "editor"
        property bool expanded: false
    }

    // The choice in use.
    property bool expanded: false

    // The stored value has been read in by the time this runs.
    Component.onCompleted: expanded = stored.expanded

    /** Takes the choice, for this run and the next ones. */
    function setExpanded(value: bool): void {
        expanded = value;
        stored.expanded = value;
        stored.sync();
    }
}
