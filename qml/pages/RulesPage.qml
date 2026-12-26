// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Rules page: numbered colour-coded routing rules list, search & rule-type
 * filter, and Rule Providers dialog with manual refresh.
 */
Kirigami.Page {
    id: page

    title: I18n.t("kde.nav.rules")
    padding: 0

    property string searchText: ""
    property string typeFilter: "all"

    readonly property var availableTypes: {
        const set = {};
        const list = ClashStore.rules;
        if (Array.isArray(list)) {
            for (let i = 0; i < list.length; ++i) {
                if (list[i] && list[i].type)
                    set[String(list[i].type)] = true;
            }
        }
        return ["all"].concat(Object.keys(set).sort());
    }

    readonly property var filteredRules: {
        const list = ClashStore.rules;
        if (!Array.isArray(list))
            return [];
        const needle = searchText.trim().toLowerCase();
        const out = [];
        for (let i = 0; i < list.length; ++i) {
            const rule = list[i];
            if (!rule)
                continue;
            const kind = String(rule.type || "");
            if (typeFilter !== "all" && kind !== typeFilter)
                continue;
            const payload = String(rule.payload || "");
            const proxy = String(rule.proxy || "");
            if (needle.length > 0) {
                const hay = (kind + " " + payload + " " + proxy).toLowerCase();
                if (hay.indexOf(needle) < 0)
                    continue;
            }
            out.push({
                "number": i + 1,
                "type": kind,
                "payload": payload,
                "proxy": proxy,
                "size": Number(rule.size || 0)
            });
        }
        return out;
    }

    readonly property var providersList: {
        const map = ClashStore.ruleProviders;
        if (!map || typeof map !== "object")
            return [];
        return Object.keys(map).sort().map(function (key) {
            return map[key];
        });
    }

    function proxyColor(proxy: string): color {
        const upper = (proxy || "").toUpperCase();
        if (upper === "DIRECT")
            return Kirigami.Theme.positiveTextColor;
        if (upper === "REJECT" || upper === "REJECT-DROP")
            return Kirigami.Theme.negativeTextColor;
        return Kirigami.Theme.highlightColor;
    }

    actions: [
        Kirigami.Action {
            text: I18n.t("kde.rules.providers") + (page.providersList.length > 0 ? (" (" + page.providersList.length + ")") : "")
            // A rack of stored lists, the meaning the reference app gives this button
            // (Material's Storage); not the document stack, which is Profiles in the sidebar.
            icon.name: "drive-multidisk"
            onTriggered: providersDialog.open()
        },
        Kirigami.Action {
            text: I18n.t("kde.rules.refresh")
            icon.name: "view-refresh"
            enabled: RunState.coreRunning
            onTriggered: ClashStore.refresh(true)
        }
    ]

    // The type filter and the rule count move below the search field once the
    // bar is too narrow for all of them side by side.
    readonly property int toolbarRows: {
        const gap = toolbarLayout.columnSpacing;
        const needed = filterField.Layout.minimumWidth + typeBox.Layout.preferredWidth + ruleCountLabel.implicitWidth + gap * 3;
        return toolbarLayout.width >= needed ? 1 : 2;
    }

    header: QQC2.ToolBar {
        contentItem: GridLayout {
            id: toolbarLayout
            columns: page.toolbarRows === 1 ? 4 : 3
            columnSpacing: Kirigami.Units.smallSpacing
            rowSpacing: Kirigami.Units.smallSpacing

            Kirigami.SearchField {
                id: filterField
                Layout.row: 0
                Layout.column: 0
                Layout.columnSpan: page.toolbarRows
                Layout.fillWidth: true
                Layout.minimumWidth: 120
                Layout.maximumWidth: 380
                placeholderText: I18n.t("kde.rules.searchPlaceholder")
                text: page.searchText
                onTextChanged: page.searchText = text
            }

            QQC2.ComboBox {
                id: typeBox
                Layout.row: page.toolbarRows - 1
                Layout.column: page.toolbarRows === 1 ? 1 : 0
                Layout.preferredWidth: 165
                model: page.availableTypes
                displayText: currentIndex <= 0 ? I18n.t("kde.rules.allTypes") : currentText
                onActivated: function (idx) {
                    if (idx >= 0 && idx < page.availableTypes.length)
                        page.typeFilter = page.availableTypes[idx];
                }
            }

            Item {
                Layout.fillWidth: true
                Layout.row: page.toolbarRows - 1
                Layout.column: page.toolbarRows === 1 ? 2 : 1
            }

            QQC2.Label {
                id: ruleCountLabel
                Layout.row: page.toolbarRows - 1
                Layout.column: page.toolbarRows === 1 ? 3 : 2
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                color: Kirigami.Theme.disabledTextColor
                text: I18n.t("kde.rules.ruleCount", { "count": page.filteredRules.length })
            }
        }
    }

    QQC2.ScrollView {
        anchors.fill: parent

        ListView {
            id: rulesList
            clip: true
            model: page.filteredRules

            Kirigami.PlaceholderMessage {
                anchors.centerIn: parent
                width: parent.width - (Kirigami.Units.largeSpacing * 4)
                visible: rulesList.count === 0
                icon.source: AppIcons.rules
                text: I18n.t("kde.rules.noRules")
                explanation: I18n.t("kde.rules.noRulesHint")
            }

            delegate: Rectangle {
                id: ruleRow
                required property var modelData
                required property int index

                width: rulesList.width
                implicitHeight: 40
                color: (index % 2 === 1)
                    ? Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.03)
                    : "transparent"

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: Kirigami.Units.largeSpacing
                    anchors.rightMargin: Kirigami.Units.largeSpacing
                    spacing: Kirigami.Units.mediumSpacing

                    QQC2.Label {
                        Layout.preferredWidth: 44
                        // The number ends next to the column after it: at its
                        // right, or at its left where the page reads from there.
                        horizontalAlignment: ruleRow.mirrored ? Text.AlignLeft : Text.AlignRight
                        font.family: "monospace"
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        color: Kirigami.Theme.disabledTextColor
                        text: "#" + ruleRow.modelData.number
                    }

                    Rectangle {
                        Layout.preferredWidth: 118
                        Layout.preferredHeight: 22
                        radius: 4
                        color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.08)

                        QQC2.Label {
                            anchors.centerIn: parent
                            font.pointSize: Kirigami.Theme.smallFont.pointSize - 1
                            text: ruleRow.modelData.type
                            elide: Text.ElideRight
                        }
                    }

                    QQC2.Label {
                        Layout.fillWidth: true
                        font.family: "monospace"
                        elide: Text.ElideRight
                        text: ruleRow.modelData.payload.length > 0 ? ruleRow.modelData.payload : "—"
                    }

                    QQC2.Label {
                        visible: ruleRow.modelData.size > 1
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        color: Kirigami.Theme.disabledTextColor
                        text: "(" + ruleRow.modelData.size + ")"
                    }

                    Rectangle {
                        Layout.preferredWidth: Math.max(76, proxyLbl.implicitWidth + 14)
                        Layout.preferredHeight: 22
                        radius: 4
                        color: {
                            const c = page.proxyColor(ruleRow.modelData.proxy);
                            return Qt.rgba(c.r, c.g, c.b, 0.16);
                        }

                        QQC2.Label {
                            id: proxyLbl
                            anchors.centerIn: parent
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            font.bold: true
                            color: page.proxyColor(ruleRow.modelData.proxy)
                            text: ruleRow.modelData.proxy
                        }
                    }
                }
            }
        }
    }

    // ---- Rule Providers Dialog ----
    Kirigami.Dialog {
        id: providersDialog
        title: I18n.t("kde.rules.providers")
        preferredWidth: 520
        padding: Kirigami.Units.largeSpacing
        standardButtons: Kirigami.Dialog.Close

        customFooterActions: [
            Kirigami.Action {
                text: I18n.t("kde.rules.updateAllProviders")
                icon.name: "view-refresh"
                enabled: page.providersList.length > 0
                onTriggered: {
                    for (let i = 0; i < page.providersList.length; ++i) {
                        const p = page.providersList[i];
                        if (p && p.name)
                            ClashStore.updateRuleProvider(String(p.name));
                    }
                }
            }
        ]

        ColumnLayout {
            spacing: Kirigami.Units.smallSpacing

            Kirigami.PlaceholderMessage {
                Layout.fillWidth: true
                visible: page.providersList.length === 0
                text: I18n.t("kde.rules.noProviders")
            }

            Repeater {
                model: page.providersList

                delegate: Rectangle {
                    id: provCard
                    required property var modelData

                    Layout.fillWidth: true
                    implicitHeight: provRow.implicitHeight + Kirigami.Units.mediumSpacing * 2
                    radius: Kirigami.Units.cornerRadius
                    color: Kirigami.Theme.alternateBackgroundColor
                    border.width: 1
                    border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.12)

                    RowLayout {
                        id: provRow
                        anchors.fill: parent
                        anchors.margins: Kirigami.Units.mediumSpacing
                        spacing: Kirigami.Units.smallSpacing

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            QQC2.Label {
                                font.bold: true
                                text: String(provCard.modelData.name || "")
                            }

                            QQC2.Label {
                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                color: Kirigami.Theme.disabledTextColor
                                text: (provCard.modelData.vehicleType || "") + " · "
                                    + (provCard.modelData.behavior || "") + " · "
                                    + I18n.t("kde.rules.ruleCount", { "count": Number(provCard.modelData.ruleCount || 0) })
                            }
                        }

                        QQC2.Button {
                            text: I18n.t("kde.rules.updateProvider")
                            icon.name: "view-refresh"
                            onClicked: ClashStore.updateRuleProvider(String(provCard.modelData.name || ""))
                        }
                    }
                }
            }
        }
    }
}
