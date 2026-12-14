// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtCore
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Connections page: active/closed tabs, network filter, search, sort, pause,
 * close one/all, clear closed, and detail sheet.
 */
Kirigami.Page {
    id: page

    title: I18n.t("kde.nav.connections")
    padding: 0

    property bool showClosed: false
    property string networkFilter: "all" // "all" | "tcp" | "udp"
    property string sortBy: "newest" // "newest" | "download" | "upload" | "host"
    property string searchText: ""
    property var selectedConnection: null

    Settings {
        id: colSettings
        category: "connectionsColumns"
        property bool showProcess: true
        property bool showRule: true
        property bool showChain: true
        property bool showTraffic: true
        property bool showSource: false
    }

    Component.onCompleted: {
        if (RunState.coreRunning)
            ConnectionsStore.start();
    }

    readonly property Connections _runStateWatch: Connections {
        target: RunState
        function onCoreRunningChanged() {
            if (RunState.coreRunning)
                ConnectionsStore.start();
            else
                ConnectionsStore.stop();
        }
    }

    readonly property var filteredConnections: {
        const source = showClosed ? ConnectionsStore.closedList : ConnectionsStore.activeList;
        if (!Array.isArray(source))
            return [];
        const needle = searchText.trim().toLowerCase();
        const out = source.filter(function (item) {
            if (!item)
                return false;
            if (networkFilter !== "all" && item.network !== networkFilter)
                return false;
            if (needle.length > 0) {
                const hay = (item.host + " " + item.process + " " + item.rule + " " + item.rulePayload + " " + item.chainsText + " " + item.destination).toLowerCase();
                if (hay.indexOf(needle) < 0)
                    return false;
            }
            return true;
        });

        if (sortBy === "download") {
            out.sort(function (a, b) { return b.download - a.download; });
        } else if (sortBy === "upload") {
            out.sort(function (a, b) { return b.upload - a.upload; });
        } else if (sortBy === "host") {
            out.sort(function (a, b) { return a.host.localeCompare(b.host); });
        } else {
            out.sort(function (a, b) { return b.startMs - a.startMs; });
        }
        return out;
    }

    actions: [
        Kirigami.Action {
            text: I18n.t("kde.m4.columns")
            icon.name: "view-column-chooser"
            onTriggered: columnMenu.popup()
        },
        Kirigami.Action {
            text: ConnectionsStore.paused ? I18n.t("kde.connections.resume") : I18n.t("kde.connections.pause")
            icon.name: ConnectionsStore.paused ? "media-playback-start" : "media-playback-pause"
            onTriggered: ConnectionsStore.togglePause()
        },
        Kirigami.Action {
            text: I18n.t("kde.connections.clearClosed")
            icon.name: "edit-clear"
            visible: page.showClosed
            enabled: ConnectionsStore.closedList.length > 0
            onTriggered: ConnectionsStore.clearClosed()
        },
        Kirigami.Action {
            text: I18n.t("kde.connections.closeAll")
            icon.name: "network-disconnect"
            visible: !page.showClosed
            enabled: RunState.coreRunning && ConnectionsStore.activeList.length > 0
            onTriggered: ConnectionsStore.closeAll()
        }
    ]

    // Rows the filter bar is laid out on. 1 while all of its controls fit side
    // by side; 2 once the network filter and the sort order have to move below
    // the tabs and search field; 3 when the tabs and the search field need a
    // row each as well; 4 when the network filter and the sort order cannot
    // share a row either. Measured on the controls themselves, so it holds for
    // every language and font size.
    readonly property int toolbarRows: {
        const gap = toolbarLayout.columnSpacing;
        const tabs = tabGroup.implicitWidth;
        const search = filterField.Layout.minimumWidth;
        const network = networkGroup.implicitWidth;
        const sort = sortGroup.implicitWidth;
        const width = toolbarLayout.width;
        if (width >= tabs + search + network + sort + networkSeparator.implicitWidth + gap * 5)
            return 1;
        if (width >= Math.max(tabs, network) + gap + Math.max(search, sort + gap))
            return 2;
        if (width >= network + sort + gap * 2)
            return 3;
        return 4;
    }

    header: QQC2.ToolBar {
        contentItem: GridLayout {
            id: toolbarLayout
            columns: page.toolbarRows === 1 ? 6 : 3
            columnSpacing: Kirigami.Units.smallSpacing
            rowSpacing: Kirigami.Units.smallSpacing

            // Active / Closed tabs
            RowLayout {
                id: tabGroup
                Layout.row: 0
                Layout.column: 0
                Layout.columnSpan: page.toolbarRows === 1 ? 1 : 3
                Layout.fillHeight: true
                spacing: Kirigami.Units.smallSpacing

                RowLayout {
                    spacing: 2

                    QQC2.ToolButton {
                        text: I18n.t("kde.connections.activeTab", { "count": ConnectionsStore.activeList.length })
                        checkable: true
                        autoExclusive: true
                        checked: !page.showClosed
                        onClicked: page.showClosed = false
                    }

                    QQC2.ToolButton {
                        text: I18n.t("kde.connections.closedTab", { "count": ConnectionsStore.closedList.length })
                        checkable: true
                        autoExclusive: true
                        checked: page.showClosed
                        onClicked: page.showClosed = true
                    }
                }

                QQC2.ToolSeparator {}
            }

            Kirigami.SearchField {
                id: filterField
                Layout.row: page.toolbarRows >= 3 ? 1 : 0
                Layout.column: page.toolbarRows === 1 ? 1 : 0
                Layout.columnSpan: page.toolbarRows === 1 ? 1 : 3
                Layout.fillWidth: true
                Layout.minimumWidth: 120
                Layout.maximumWidth: 320
                placeholderText: I18n.t("kde.connections.searchPlaceholder")
                text: page.searchText
                onTextChanged: page.searchText = text
            }

            // Pushes the filters on the last row to the right edge.
            Item {
                visible: page.toolbarRows !== 4
                Layout.fillWidth: true
                Layout.row: page.toolbarRows - 1
                Layout.column: page.toolbarRows === 1 ? 2 : 1
            }

            QQC2.ToolSeparator {
                id: networkSeparator
                visible: page.toolbarRows === 1
                Layout.row: 0
                Layout.column: 3
            }

            // Network filter
            RowLayout {
                id: networkGroup
                Layout.row: page.toolbarRows - 1
                Layout.column: page.toolbarRows === 1 ? 4 : 0
                Layout.fillHeight: true
                spacing: 2

                Repeater {
                    model: [
                        { "id": "all", "key": "kde.connections.allNetworks" },
                        { "id": "tcp", "key": "kde.connections.tcp" },
                        { "id": "udp", "key": "kde.connections.udp" }
                    ]
                    delegate: QQC2.ToolButton {
                        required property var modelData
                        text: I18n.t(modelData.key)
                        checkable: true
                        autoExclusive: true
                        checked: page.networkFilter === modelData.id
                        onClicked: page.networkFilter = modelData.id
                    }
                }
            }

            // What the connections are ordered by.
            RowLayout {
                id: sortGroup
                Layout.row: page.toolbarRows - 1
                Layout.column: page.toolbarRows === 1 ? 5 : (page.toolbarRows === 4 ? 0 : 2)
                Layout.fillHeight: true
                spacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    text: I18n.t("kde.sortBy") + I18n.colon
                    color: Kirigami.Theme.disabledTextColor
                }

                QQC2.ComboBox {
                    Layout.preferredWidth: 120
                    model: [
                        { "id": "newest", "label": I18n.t("kde.connections.sortNewest") },
                        { "id": "download", "label": I18n.t("kde.connections.sortDownload") },
                        { "id": "upload", "label": I18n.t("kde.connections.sortUpload") },
                        { "id": "host", "label": I18n.t("kde.connections.sortHost") }
                    ]
                    textRole: "label"
                    onActivated: function (idx) {
                        const order = ["newest", "download", "upload", "host"];
                        if (idx >= 0 && idx < order.length)
                            page.sortBy = order[idx];
                    }
                }
            }
        }
    }

    QQC2.ScrollView {
        anchors.fill: parent

        ListView {
            id: listView
            clip: true
            model: page.filteredConnections

            Kirigami.PlaceholderMessage {
                anchors.centerIn: parent
                width: parent.width - (Kirigami.Units.largeSpacing * 4)
                visible: listView.count === 0
                icon.name: "network-connect"
                text: I18n.t("kde.connections.noConnections")
                explanation: I18n.t("kde.connections.noConnectionsHint")
            }

            delegate: QQC2.ItemDelegate {
                id: row
                required property var modelData
                required property int index

                width: listView.width
                highlighted: page.selectedConnection !== null && page.selectedConnection.id === modelData.id
                onClicked: {
                    page.selectedConnection = modelData;
                    detailSheet.open();
                }

                contentItem: RowLayout {
                    spacing: Kirigami.Units.mediumSpacing

                    // Network pill
                    Rectangle {
                        Layout.preferredWidth: 42
                        Layout.preferredHeight: 22
                        radius: 4
                        color: row.modelData.network === "udp"
                            ? Qt.rgba(Kirigami.Theme.neutralTextColor.r, Kirigami.Theme.neutralTextColor.g, Kirigami.Theme.neutralTextColor.b, 0.16)
                            : Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, 0.15)

                        QQC2.Label {
                            anchors.centerIn: parent
                            font.pointSize: Kirigami.Theme.smallFont.pointSize - 1
                            font.bold: true
                            color: row.modelData.network === "udp" ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.highlightColor
                            text: row.modelData.network.toUpperCase()
                        }
                    }

                    // Host + process + rule/chain subtitle
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Kirigami.Units.smallSpacing

                            QQC2.Label {
                                Layout.fillWidth: true
                                font.bold: true
                                elide: Text.ElideRight
                                text: row.modelData.host
                            }

                            QQC2.Label {
                                visible: colSettings.showProcess && row.modelData.process.length > 0
                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                color: Kirigami.Theme.disabledTextColor
                                text: row.modelData.process
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            visible: colSettings.showRule || colSettings.showChain || colSettings.showSource
                            spacing: Kirigami.Units.smallSpacing

                            QQC2.Label {
                                Layout.fillWidth: true
                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                color: Kirigami.Theme.disabledTextColor
                                elide: Text.ElideRight
                                text: {
                                    const parts = [];
                                    if (colSettings.showRule && row.modelData.rule)
                                        parts.push(row.modelData.rule + (row.modelData.rulePayload ? ("(" + row.modelData.rulePayload + ")") : ""));
                                    if (colSettings.showChain && row.modelData.chainsText)
                                        parts.push(row.modelData.chainsText);
                                    if (colSettings.showSource && row.modelData.source)
                                        parts.push(row.modelData.source);
                                    return parts.join("  ·  ");
                                }
                            }
                        }
                    }

                    // Totals
                    ColumnLayout {
                        visible: colSettings.showTraffic
                        Layout.preferredWidth: 110
                        spacing: 2

                        QQC2.Label {
                            Layout.alignment: Qt.AlignRight
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            color: Kirigami.Theme.highlightColor
                            text: "↓ " + Traffic.formatBytes(row.modelData.download)
                        }

                        QQC2.Label {
                            Layout.alignment: Qt.AlignRight
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            color: Kirigami.Theme.positiveTextColor
                            text: "↑ " + Traffic.formatBytes(row.modelData.upload)
                        }
                    }

                    QQC2.ToolButton {
                        visible: !page.showClosed
                        icon.name: "window-close"
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.text: I18n.t("kde.connections.closeConnection")
                        onClicked: ConnectionsStore.closeOne(row.modelData.id)
                    }
                }
            }
        }
    }

    // ---- Column Manager Menu ----
    QQC2.Menu {
        id: columnMenu
        QQC2.MenuItem {
            text: I18n.t("kde.m4.colProcess")
            checkable: true
            checked: colSettings.showProcess
            onToggled: colSettings.showProcess = checked
        }
        QQC2.MenuItem {
            text: I18n.t("kde.m4.colRule")
            checkable: true
            checked: colSettings.showRule
            onToggled: colSettings.showRule = checked
        }
        QQC2.MenuItem {
            text: I18n.t("kde.m4.colChain")
            checkable: true
            checked: colSettings.showChain
            onToggled: colSettings.showChain = checked
        }
        QQC2.MenuItem {
            text: I18n.t("kde.m4.colTraffic")
            checkable: true
            checked: colSettings.showTraffic
            onToggled: colSettings.showTraffic = checked
        }
        QQC2.MenuItem {
            text: I18n.t("kde.m4.colSource")
            checkable: true
            checked: colSettings.showSource
            onToggled: colSettings.showSource = checked
        }
    }

    // ---- Connection Detail Dialog ----
    Kirigami.Dialog {
        id: detailSheet
        title: I18n.t("kde.connections.details")
        preferredWidth: 500
        padding: Kirigami.Units.largeSpacing
        standardButtons: Kirigami.Dialog.Close

        Kirigami.FormLayout {
            readonly property var conn: page.selectedConnection || ({})

            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.connections.host") + I18n.colon
                text: parent.conn.host || "—"
            }
            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.connections.network") + I18n.colon
                text: (parent.conn.network || "").toUpperCase() + (parent.conn.type ? (" (" + parent.conn.type + ")") : "")
            }
            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.connections.source") + I18n.colon
                text: parent.conn.source || "—"
            }
            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.connections.destination") + I18n.colon
                text: parent.conn.destination || "—"
            }
            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.connections.process") + I18n.colon
                text: parent.conn.processPath || parent.conn.process || "—"
                wrapMode: Text.WrapAnywhere
            }
            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.connections.rule") + I18n.colon
                text: (parent.conn.rule || "—") + (parent.conn.rulePayload ? (" · " + parent.conn.rulePayload) : "")
            }
            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.connections.chains") + I18n.colon
                text: parent.conn.chainsText || "—"
                wrapMode: Text.WordWrap
            }
            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.connections.traffic") + I18n.colon
                text: "↑ " + Traffic.formatBytes(parent.conn.upload || 0) + "  /  ↓ " + Traffic.formatBytes(parent.conn.download || 0)
            }
            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.connections.started") + I18n.colon
                text: parent.conn.start || "—"
            }
            QQC2.Button {
                visible: !page.showClosed && Boolean(parent.conn.id)
                text: I18n.t("kde.connections.closeConnection")
                icon.name: "window-close"
                onClicked: {
                    ConnectionsStore.closeOne(String(parent.conn.id));
                    detailSheet.close();
                }
            }
        }
    }
}
