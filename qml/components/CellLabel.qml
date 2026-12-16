// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2

/**
 * A cell of a table: its text is cut with an ellipsis when the column is too
 * narrow for it, and shown in full in a tooltip then.
 */
QQC2.Label {
    id: cell

    elide: Text.ElideRight

    HoverHandler {
        id: cellHover
    }

    QQC2.ToolTip.visible: cellHover.hovered && cell.truncated
    QQC2.ToolTip.delay: 400
    QQC2.ToolTip.text: cell.text
}
