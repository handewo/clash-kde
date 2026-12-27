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
    /*
     * The addresses are strings, not `url` values: Kirigami's components look at
     * the length of `icon.source` to see whether there is one.
     */

    /** Routing rules: a route that forks, an arrow straight on and one turning off. */
    readonly property string rules: Qt.resolvedUrl("icons/rules.svg").toString()

    /** Script logs: lines of output over the prompt a script ran at. */
    readonly property string scriptLogs: Qt.resolvedUrl("icons/script-logs.svg").toString()

    /** A script: the prompt alone, for a profile's menu and for the global script's card. */
    readonly property string script: Qt.resolvedUrl("icons/script.svg").toString()

    /** Chain mode: one proxy through another, an arrow from one node to the next. */
    readonly property string chain: Qt.resolvedUrl("icons/chain.svg").toString()
}
