// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Network Tools dialog: configurable Latency Test targets (`test_delay`) and
 * Egress IP / Geolocation inspector (`get_ip_info`).
 */
Kirigami.Dialog {
    id: dialog

    property var ipInfo: null
    property bool loadingIp: false
    property string ipError: ""

    property var targets: [
        { "name": "Google", "url": "https://www.google.com/generate_204", "delay": -1 },
        { "name": "GitHub", "url": "https://github.com", "delay": -1 },
        { "name": "Cloudflare", "url": "https://cp.cloudflare.com/generate_204", "delay": -1 },
        { "name": "YouTube", "url": "https://www.youtube.com/generate_204", "delay": -1 }
    ]

    title: I18n.t("kde.settings.toolsConfig")
    preferredWidth: 580
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Close

    function loadAndOpen() {
        open();
        refreshIp();
    }

    function refreshIp() {
        loadingIp = true;
        ipError = "";
        Api.getIpInfo().then(function (info) {
            loadingIp = false;
            ipInfo = info;
        }, function (err) {
            loadingIp = false;
            ipError = (err && err.detail) ? String(err.detail) : I18n.t("kde.tools.lookupFailed");
        });
    }

    function testOne(index: int) {
        if (index < 0 || index >= targets.length)
            return;
        const copy = targets.slice();
        copy[index] = Object.assign({}, copy[index], { "delay": -2 });
        targets = copy;

        Api.testDelay(copy[index].url).then(function (ms) {
            const next = targets.slice();
            if (index < next.length)
                next[index] = Object.assign({}, next[index], { "delay": Number(ms || 0) });
            targets = next;
        }, function () {
            const next = targets.slice();
            if (index < next.length)
                next[index] = Object.assign({}, next[index], { "delay": 10000 });
            targets = next;
        });
    }

    function testAll() {
        for (let i = 0; i < targets.length; ++i)
            testOne(i);
    }

    ColumnLayout {
        spacing: Kirigami.Units.mediumSpacing

        // ---- IP Information ----
        RowLayout {
            Layout.fillWidth: true
            Kirigami.Heading { level: 4; text: I18n.t("kde.m4.ipInfo") }
            Item { Layout.fillWidth: true }
            QQC2.ToolButton {
                icon.name: "view-refresh"
                enabled: !dialog.loadingIp
                onClicked: dialog.refreshIp()
            }
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: ipCol.implicitHeight + Kirigami.Units.mediumSpacing * 2
            radius: Kirigami.Units.cornerRadius
            color: Kirigami.Theme.alternateBackgroundColor
            border.width: 1
            border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.12)

            ColumnLayout {
                id: ipCol
                anchors.fill: parent
                anchors.margins: Kirigami.Units.mediumSpacing
                spacing: 4

                QQC2.Label {
                    font.family: "monospace"
                    font.bold: true
                    text: dialog.loadingIp
                        ? "…"
                        : (dialog.ipInfo && dialog.ipInfo.ip
                            ? dialog.ipInfo.ip
                            : (dialog.ipError || "—"))
                }

                QQC2.Label {
                    visible: Boolean(dialog.ipInfo && dialog.ipInfo.ip)
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    color: Kirigami.Theme.disabledTextColor
                    text: dialog.ipInfo
                        ? ([dialog.ipInfo.country, dialog.ipInfo.region, dialog.ipInfo.city].filter(Boolean).join(" · ")
                            + (dialog.ipInfo.isp ? ("  —  " + dialog.ipInfo.isp) : "")
                            + (dialog.ipInfo.asn ? (" (" + dialog.ipInfo.asn + ")") : ""))
                        : ""
                }
            }
        }

        Kirigami.Separator { Layout.fillWidth: true }

        // ---- Latency Tests ----
        RowLayout {
            Layout.fillWidth: true
            Kirigami.Heading { level: 4; text: I18n.t("kde.m4.latencyTests") }
            Item { Layout.fillWidth: true }
            QQC2.Button {
                text: I18n.t("kde.m4.runAllTests")
                icon.name: "speedometer"
                onClicked: dialog.testAll()
            }
        }

        RowLayout {
            Layout.fillWidth: true
            QQC2.TextField {
                id: addNameField
                Layout.preferredWidth: 110
                placeholderText: I18n.t("kde.tools.labelPlaceholder")
            }
            QQC2.TextField {
                id: addUrlField
                Layout.fillWidth: true
                placeholderText: "https://example.com"
            }
            QQC2.Button {
                text: I18n.t("kde.m4.add")
                enabled: addUrlField.text.trim().length > 0
                onClicked: {
                    dialog.targets = dialog.targets.concat([{
                        "name": addNameField.text.trim() || addUrlField.text.trim(),
                        "url": addUrlField.text.trim(),
                        "delay": -1
                    }]);
                    addNameField.text = "";
                    addUrlField.text = "";
                }
            }
        }

        Repeater {
            model: dialog.targets
            delegate: RowLayout {
                id: tRow
                required property var modelData
                required property int index
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    Layout.preferredWidth: 110
                    font.bold: true
                    elide: Text.ElideRight
                    text: String(tRow.modelData.name || "")
                }

                QQC2.Label {
                    Layout.fillWidth: true
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    color: Kirigami.Theme.disabledTextColor
                    elide: Text.ElideMiddle
                    text: String(tRow.modelData.url || "")
                }

                QQC2.Label {
                    Layout.preferredWidth: 74
                    horizontalAlignment: Text.AlignRight
                    font.bold: tRow.modelData.delay > 0 && tRow.modelData.delay < 10000
                    color: tRow.modelData.delay >= 10000 || tRow.modelData.delay === 0
                        ? Kirigami.Theme.negativeTextColor
                        : (tRow.modelData.delay > 0 ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.disabledTextColor)
                    text: tRow.modelData.delay === -2 ? "…"
                        : (tRow.modelData.delay === -1 ? "—"
                        : (tRow.modelData.delay >= 10000 ? I18n.t("kde.proxies.timeout") : (tRow.modelData.delay + " ms")))
                }

                QQC2.ToolButton {
                    icon.name: "speedometer"
                    onClicked: dialog.testOne(tRow.index)
                }

                QQC2.ToolButton {
                    icon.name: "edit-delete"
                    onClicked: {
                        const next = dialog.targets.slice();
                        next.splice(tRow.index, 1);
                        dialog.targets = next;
                    }
                }
            }
        }
    }
}
