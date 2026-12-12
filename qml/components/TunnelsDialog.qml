// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Mihomo port-forwarding `tunnels` list manager (`tcp/udp, listen, target, proxy`).
 */
Kirigami.Dialog {
    id: dialog

    property var tunnels: []

    title: I18n.t("kde.settings.tunnelsConfig")
    preferredWidth: 580
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel

    function loadAndOpen() {
        const cfg = ClashStore.runtimeConfig || {};
        const raw = cfg.tunnels;
        tunnels = (raw && typeof raw.length === "number") ? raw.slice() : [];
        netCombo.currentIndex = 0;
        listenField.text = "127.0.0.1:6553";
        targetField.text = "8.8.8.8:53";
        proxyField.text = "Proxy";
        open();
    }

    onAccepted: {
        ClashStore.patchConfig({ "tunnels": tunnels }).then(function () {
            Notice.success(I18n.t("kde.settings.tunnelsConfig"), "");
        }, function () {});
    }

    ColumnLayout {
        spacing: Kirigami.Units.mediumSpacing

        RowLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing

            QQC2.ComboBox {
                id: netCombo
                Layout.preferredWidth: 96
                model: ["tcp/udp", "tcp", "udp"]
            }

            QQC2.TextField {
                id: listenField
                Layout.preferredWidth: 130
                placeholderText: "127.0.0.1:6553"
            }

            QQC2.TextField {
                id: targetField
                Layout.fillWidth: true
                placeholderText: "8.8.8.8:53"
            }

            QQC2.TextField {
                id: proxyField
                Layout.preferredWidth: 110
                placeholderText: "Proxy"
            }

            QQC2.Button {
                text: I18n.t("kde.m4.add")
                enabled: listenField.text.trim().length > 0 && targetField.text.trim().length > 0
                onClicked: {
                    const entry = netCombo.currentText + "," + listenField.text.trim() + "," + targetField.text.trim()
                        + (proxyField.text.trim().length > 0 ? ("," + proxyField.text.trim()) : "");
                    dialog.tunnels = dialog.tunnels.concat([entry]);
                }
            }
        }

        Repeater {
            model: dialog.tunnels
            delegate: RowLayout {
                id: tRow
                required property var modelData
                required property int index
                Layout.fillWidth: true

                QQC2.Label {
                    Layout.fillWidth: true
                    font.family: "monospace"
                    elide: Text.ElideRight
                    text: typeof tRow.modelData === "string" ? tRow.modelData : JSON.stringify(tRow.modelData)
                }

                QQC2.ToolButton {
                    icon.name: "edit-delete"
                    onClicked: {
                        const next = dialog.tunnels.slice();
                        next.splice(tRow.index, 1);
                        dialog.tunnels = next;
                    }
                }
            }
        }
    }
}
