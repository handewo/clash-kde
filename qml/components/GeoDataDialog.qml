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
 * MMDB and the ASN database): an update, which the core does itself. The
 * dialog says where the core downloads them from.
 */
Kirigami.Dialog {
    id: dialog

    property bool busy: false
    property string statusMsg: ""
    property bool statusError: false

    /** The release on GitHub from where the core downloads its GeoData. */
    readonly property string releaseUrl: Backend.geodataUrl()

    title: I18n.t("kde.settings.geoData")
    preferredWidth: 480
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Close

    /** The address as a link that shows itself. */
    function linkedUrl(url: string): string {
        return "<a href=\"" + url + "\">" + url + "</a>";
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
     * and the buttons of its own it offers, with their icons.
     */
    function smokeState(): var {
        return {
            "open": visible,
            "title": title,
            "url": releaseUrl,
            "source": sourceMessage.text,
            "noteShown": sourceMessage.visible && sourceMessage.opacity > 0.99
                && sourceMessage.width > 0 && sourceMessage.height > 0,
            "noteBottom": sourceMessage.mapToItem(dialog.contentItem, 0, sourceMessage.height).y,
            "contentHeight": dialog.contentItem.height,
            "buttons": [updateButton.text + "|" + updateButton.icon.name],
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

        Kirigami.FormLayout {
            Layout.fillWidth: true

            RowLayout {
                Kirigami.FormData.label: I18n.t("kde.core.maintenance") + I18n.colon
                spacing: Kirigami.Units.smallSpacing

                QQC2.Button {
                    id: updateButton
                    text: I18n.t("kde.core.updateGeo")
                    icon.name: "download"
                    // The core downloads the files.
                    enabled: !dialog.busy && RunState.coreRunning
                    onClicked: dialog.update()
                }
            }
        }
    }
}
