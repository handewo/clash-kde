// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Stack of dismissible Kirigami inline messages driven by the `Notice`
 * singleton.
 */
ColumnLayout {
    id: overlay

    spacing: Kirigami.Units.smallSpacing
    visible: Notice.items.length > 0

    /** Takes a notice down once the current round of changes to the list is over. */
    function dismissLater(id: int) {
        Qt.callLater(function () {
            Notice.dismiss(id);
        });
    }

    Repeater {
        model: Notice.items

        delegate: Kirigami.InlineMessage {
            id: banner
            required property var modelData

            Layout.fillWidth: true
            visible: true
            showCloseButton: true
            type: {
                switch (modelData.severity) {
                case "error":
                    return Kirigami.MessageType.Error;
                case "warning":
                    return Kirigami.MessageType.Warning;
                case "success":
                    return Kirigami.MessageType.Positive;
                default:
                    return Kirigami.MessageType.Information;
                }
            }
            text: modelData.detail && modelData.detail.length > 0
                ? modelData.text + I18n.colon + " " + modelData.detail
                : modelData.text
            // The close button hides the message, and the notice goes with it. That is
            // done later: a notice the timer takes away meanwhile is leaving the list
            // by itself, and changing the list while it is being changed is a binding loop.
            onVisibleChanged: {
                if (!visible)
                    overlay.dismissLater(modelData.id);
            }
        }
    }
}
