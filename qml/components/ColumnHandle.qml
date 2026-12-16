// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick

import org.kde.kirigami as Kirigami

/**
 * The line between two column headings of a table, dragged to move it.
 *
 * While it is dragged, `dragged` reports how far it has moved since the press,
 * in pixels, positive to the right. Double-clicking it asks for the column on
 * its left to get its default width back.
 */
MouseArea {
    id: handle

    property real _startX: 0

    /** The user dragged the line: this many pixels since the press, positive to the right. */
    signal dragged(real distance)

    /** The user double-clicked the line. */
    signal resetRequested()

    width: 6
    hoverEnabled: true
    cursorShape: Qt.SplitHCursor

    onPressed: function (mouse) {
        _startX = mapToItem(null, mouse.x, 0).x;
    }

    onPositionChanged: function (mouse) {
        if (!pressed)
            return;
        dragged(mapToItem(null, mouse.x, 0).x - _startX);
    }

    onDoubleClicked: resetRequested()

    Rectangle {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: (handle.containsMouse || handle.pressed) ? 2 : 1
        color: (handle.containsMouse || handle.pressed)
            ? Kirigami.Theme.highlightColor
            : Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.16)
    }
}
