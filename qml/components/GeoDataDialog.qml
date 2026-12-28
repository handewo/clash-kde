// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * The GeoData the core keeps beside its configuration (GeoIP, GeoSite, the
 * MMDB and the ASN database): an update, offered in the footer beside the
 * Close. The application brings back first a database missing from the data
 * directory, for the core exits when its update comes to open one that is
 * gone; then the core updates the ones the running configuration uses. The
 * dialog says where both download them from.
 */
Kirigami.Dialog {
    id: dialog

    property bool busy: false
    property string statusMsg: ""
    property bool statusError: false

    /** The release on GitHub from where the GeoData is downloaded. */
    readonly property string releaseUrl: Backend.geodataUrl()

    title: I18n.t("kde.settings.geoData")
    preferredWidth: 480
    padding: Kirigami.Units.largeSpacing

    // No standard button: the footer is the dialog's own, as the import
    // dialog's is (CvrImportDialog), for a standard button comes before the
    // dialog's own action in the row on this desktop, and the Close is to be
    // the last.
    standardButtons: Kirigami.Dialog.NoButton
    customFooterActions: [
        Kirigami.Action {
            id: updateAction
            text: I18n.t("kde.core.updateGeo")
            icon.name: "download"
            // A database that is missing is brought back; then the core updates.
            enabled: !dialog.busy && RunState.coreRunning
            onTriggered: dialog.update()
        },
        Kirigami.Action {
            id: closeAction
            text: I18n.t("kde.profiles.close")
            onTriggered: dialog.close()
        }
    ]

    /** The address as a link that shows itself. */
    function linkedUrl(url: string): string {
        return "<a href=\"" + url + "\">" + url + "</a>";
    }

    /**
     * The footer as the dialog shows it, for the headless self-test (`--smoke`):
     * its own buttons and the Close, each with its place in the coordinates
     * of the footer, which lies as wide as the dialog (the dialog grows wider
     * than its content where the footer needs the room).
     */
    function smokeFooter() {
        const placed = function (button) {
            if (!button || !button.visible)
                return null;
            const at = button.mapToItem(dialog.footer, 0, 0);
            return { "text": button.text, "x": at.x, "y": at.y, "width": button.width, "height": button.height,
                "enabled": button.enabled };
        };
        return {
            "width": dialog.footer.width,
            "own": [placed(dialog.customFooterButton(updateAction))],
            "close": placed(dialog.customFooterButton(closeAction))
        };
    }

    function loadAndOpen() {
        statusMsg = "";
        statusError = false;
        open();
    }

    function update() {
        if (busy)
            return;
        busy = true;
        statusMsg = "";
        Api.mihomoUpdateGeo().then(function () {
            busy = false;
            statusError = false;
            statusMsg = I18n.t("kde.core.geoUpdated");
        }, function (err) {
            busy = false;
            statusError = true;
            statusMsg = (err && err.detail) ? String(err.detail) : "";
        });
    }

    // ---- Hooks of the headless self-test (`--smoke`) ----

    /**
     * What the dialog says: where it lies in the window, where it says the
     * GeoData comes from (link included) and whether that note is on show,
     * and the button of its own it offers in the footer, with its icon.
     */
    function smokeState(): var {
        const buttons = dialog.customFooterButton(updateAction) ? [dialog.customFooterButton(updateAction)] : [];
        return {
            "open": visible,
            "title": title,
            "url": releaseUrl,
            "source": sourceMessage.text,
            "noteShown": sourceMessage.visible && sourceMessage.opacity > 0.99
                && sourceMessage.width > 0 && sourceMessage.height > 0,
            "noteBottom": sourceMessage.mapToItem(dialog.contentItem, 0, sourceMessage.height).y,
            "contentHeight": dialog.contentItem.height,
            "footer": dialog.smokeFooter(),
            "buttons": buttons.map(function (button) { return button.text + "|" + button.icon.name; }),
            "left": dialog.x,
            "top": dialog.y,
            "width": dialog.width,
            "height": dialog.height
        };
    }

    ColumnLayout {
        spacing: Kirigami.Units.mediumSpacing

        Kirigami.InlineMessage {
            id: sourceMessage

            Layout.fillWidth: true
            visible: true
            type: Kirigami.MessageType.Information
            text: I18n.t("kde.core.geoAbout", { "release": dialog.linkedUrl(dialog.releaseUrl) })
            onLinkActivated: function (link) {
                Qt.openUrlExternally(link);
            }
        }

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: dialog.statusMsg.length > 0
            type: dialog.statusError ? Kirigami.MessageType.Error : Kirigami.MessageType.Positive
            text: dialog.statusMsg
        }

    }
}
