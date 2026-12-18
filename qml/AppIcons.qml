// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

/**
 * The application's own icons, drawn the way the Breeze theme draws theirs and
 * taking the text colour like them. `icon.source` takes them; `icon.name` is
 * for the theme's.
 */
QtObject {
    /**
     * Routing rules: a route that forks, an arrow straight on and one turning off.
     *
     * The address is a string, not a `url`: Kirigami's components look at the
     * length of `icon.source` to see whether there is one.
     */
    readonly property string rules: Qt.resolvedUrl("icons/rules.svg").toString()
}
