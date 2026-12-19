// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2

/**
 * One line of text that is cut short with an ellipsis when it does not fit in
 * the width it is given, and that scrolls sideways while `active`, so that all
 * of it can be read. A text that fits never moves.
 *
 * What the label belongs to sets `active` while the pointer is over it.
 */
Item {
    id: root

    property string text: ""
    property font font

    /** Whether the text may scroll: the pointer is over what the label belongs to. */
    property bool active: false

    /** The text is wider than the label. */
    readonly property bool overflows: label.implicitWidth > width

    /** How far the text is to the left of its place, in pixels: 0 in place. */
    property real shift: 0

    /** How far the text has to go for its end to show: no more than its overflow. */
    readonly property real maxShift: Math.max(0, label.implicitWidth - width)

    /** How long the way to the end takes: 40 pixels a second, and never less than half a second. */
    readonly property int travel: Math.max(500, maxShift * 25)

    implicitWidth: label.implicitWidth
    implicitHeight: label.implicitHeight
    clip: true

    QQC2.Label {
        id: label

        // Off its place the text shows in full; in place it is cut with an ellipsis.
        x: -root.shift
        width: root.shift > 0 ? implicitWidth : root.width
        elide: root.shift > 0 ? Text.ElideNone : Text.ElideRight
        text: root.text
        font: root.font
    }

    // A moment to start reading, then the text goes to its end, waits there,
    // comes back, and begins again as long as the pointer stays.
    SequentialAnimation {
        id: cycle

        running: root.active && root.overflows
        loops: Animation.Infinite

        // It stops when the pointer leaves or the text comes to fit: then the
        // text goes back to its place.
        onStopped: {
            if (root.shift !== 0)
                settle.restart();
        }

        PauseAnimation {
            duration: 300
        }
        // Away at speed, slowing into the end, which is the part to be read: an
        // ease-in here would leave the text looking still for another half second.
        NumberAnimation {
            target: root
            property: "shift"
            from: 0
            to: root.maxShift
            duration: root.travel
            easing.type: Easing.OutQuad
        }
        PauseAnimation {
            duration: 1500
        }
        NumberAnimation {
            target: root
            property: "shift"
            from: root.maxShift
            to: 0
            duration: root.travel
            easing.type: Easing.InOutQuad
        }
    }

    NumberAnimation {
        id: settle

        target: root
        property: "shift"
        to: 0
        duration: 150
        easing.type: Easing.OutQuad
    }
}
