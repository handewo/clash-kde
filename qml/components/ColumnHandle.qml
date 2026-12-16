// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick

import org.kde.kirigami as Kirigami

/**
 * The line on the right of a column heading, dragged to change the width of a
 * column. Double-clicking it gives the column its default width back.
 *
 * `columnWidth` is the width of the column the line changes. With
 * `growsLeftward` the column lies to the right of the line, so dragging the
 * line to the left makes it wider.
 */
MouseArea {
    id: handle

    /** Width of the column this line changes. */
    property int columnWidth: 0

    /** The column lies to the right of the line. */
    property bool growsLeftward: false

    property real _startX: 0
    property int _startWidth: 0

    /** The user dragged the line: the column wants this width, in pixels. */
    signal widthRequested(int width)

    /** The user double-clicked the line. */
    signal resetRequested()

    width: 6
    hoverEnabled: true
    cursorShape: Qt.SplitHCursor

    onPressed: function (mouse) {
        _startX = mapToItem(null, mouse.x, 0).x;
        _startWidth = columnWidth;
    }

    onPositionChanged: function (mouse) {
        if (!pressed)
            return;
        // How far the line has moved since the drag began.
        const distance = mapToItem(null, mouse.x, 0).x - _startX;
        widthRequested(Math.round(_startWidth + (growsLeftward ? -distance : distance)));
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
