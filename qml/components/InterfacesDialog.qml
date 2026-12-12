// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Local network interfaces viewer (`get_network_interfaces_info`).
 */
Kirigami.Dialog {
    id: dialog

    property var interfaces: []

    title: I18n.t("kde.settings.interfacesView")
    preferredWidth: 540
    preferredHeight: 460
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Close

    function loadAndOpen() {
        open();
        Api.getNetworkInterfacesInfo().then(function (list) {
            interfaces = (list && typeof list.length === "number") ? list : [];
        }).catch(function () {
            interfaces = [];
        });
    }

    function formatAddrs(addrs: var): string {
        if (!addrs || typeof addrs.length !== "number")
            return "";
        const parts = [];
        for (let i = 0; i < addrs.length; ++i) {
            const entry = addrs[i];
            if (entry && entry.V4 && entry.V4.ip)
                parts.push("IPv4: " + entry.V4.ip);
            else if (entry && entry.V6 && entry.V6.ip)
                parts.push("IPv6: " + entry.V6.ip);
        }
        return parts.join("   ");
    }

    QQC2.ScrollView {
        Layout.preferredHeight: 360

        ListView {
            id: ifaceList
            clip: true
            model: dialog.interfaces
            spacing: Kirigami.Units.smallSpacing

            delegate: Rectangle {
                id: card
                required property var modelData
                width: ifaceList.width - 8
                implicitHeight: col.implicitHeight + Kirigami.Units.mediumSpacing * 2
                radius: Kirigami.Units.cornerRadius
                color: Kirigami.Theme.alternateBackgroundColor
                border.width: 1
                border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.12)

                ColumnLayout {
                    id: col
                    anchors.fill: parent
                    anchors.margins: Kirigami.Units.mediumSpacing
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        QQC2.Label {
                            font.bold: true
                            text: String(card.modelData.name || "")
                        }
                        Item { Layout.fillWidth: true }
                        QQC2.Label {
                            font.family: "monospace"
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            color: Kirigami.Theme.disabledTextColor
                            text: card.modelData.mac_addr ? String(card.modelData.mac_addr) : ""
                        }
                    }

                    QQC2.Label {
                        Layout.fillWidth: true
                        font.family: "monospace"
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        wrapMode: Text.WrapAnywhere
                        text: dialog.formatAddrs(card.modelData.addr)
                    }
                }
            }
        }
    }
}
