// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Connections page: a table with column headings whose widths the user drags
 * and whose columns give way one by one as the page gets narrower, with
 * active/closed tabs, network filter, search, sort, pause, close one/all,
 * clear closed, and a detail sheet.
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

    // ---- Columns of the table ----
    // Host takes the width the other columns leave. The others have a default
    // width, which the user changes by dragging the line between two
    // headings, and their widths decide whether they fit at all.
    readonly property int columnSpacing: Kirigami.Units.smallSpacing
    readonly property int hostColumnMinWidth: 150
    readonly property int closeColumnWidth: 30
    readonly property var defaultColumnWidths: ConnectionsView.defaultWidths
    readonly property var minColumnWidths: ConnectionsView.minWidths
    readonly property var maxColumnWidths: ConnectionsView.maxWidths
    readonly property var columnTitles: ({
        "network": "kde.connections.network",
        "host": "kde.connections.host",
        "rule": "kde.m4.colRule",
        "chain": "kde.m4.colChain",
        "process": "kde.connections.process",
        "traffic": "kde.m4.colTraffic"
    })

    /**
     * The columns that fit, from left to right. Host and Traffic always do.
     * The others stay only while they fit next to them, in order of
     * importance: when one has to go, the less important ones after it go too.
     */
    readonly property var columnsThatFit: {
        // What is left of the row once Host, Traffic and the close button have theirs.
        const chain = columnWidth("chain");
        const rule = columnWidth("rule");
        const network = columnWidth("network");
        const spare = listView.width - Kirigami.Units.largeSpacing * 2
            - hostColumnMinWidth - columnWidth("traffic") - (showClosed ? 0 : closeColumnWidth) - columnSpacing * 2;
        const fits = {
            "host": true,
            "traffic": true,
            "chain": spare >= chain + columnSpacing,
            "rule": spare >= chain + rule + columnSpacing * 2,
            "network": spare >= chain + rule + network + columnSpacing * 3,
            "process": spare >= chain + rule + network + columnWidth("process") + columnSpacing * 4
        };
        return ["network", "host", "rule", "chain", "process", "traffic"].filter(function (id) {
            return fits[id];
        });
    }

    /**
     * The columns on show. While a line is dragged they are the ones that were
     * on show when the drag began: one appearing halfway through, because the
     * drag made room for it, would move the line from under the pointer. They
     * are worked out again when the drag ends.
     */
    property var _columnsAtDragStart: null
    readonly property var columnsShown: _columnsAtDragStart !== null ? _columnsAtDragStart : columnsThatFit

    function columnShown(name: string): bool {
        return columnsShown.indexOf(name) >= 0;
    }

    /** The column on show to the right of the given one: "" after the last one. */
    function columnRightOf(name: string): string {
        const at = columnsShown.indexOf(name);
        return (at >= 0 && at + 1 < columnsShown.length) ? columnsShown[at + 1] : "";
    }

    function columnWidth(name: string): int {
        return name === "host" ? hostColumnWidth : ConnectionsView.width(name);
    }

    function columnMin(name: string): int {
        return name === "host" ? hostColumnMinWidth : minColumnWidths[name];
    }

    function columnMax(name: string): real {
        return name === "host" ? Infinity : maxColumnWidths[name];
    }

    function columnDefault(name: string): int {
        return name === "host" ? hostColumnMinWidth : defaultColumnWidths[name];
    }

    /** What is left for Host: the table less the other columns on show and the close button. */
    readonly property int hostColumnWidth: {
        let used = showClosed ? 0 : closeColumnWidth + columnSpacing;
        const shown = columnsShown;
        for (let i = 0; i < shown.length; ++i) {
            if (shown[i] !== "host")
                used += columnWidth(shown[i]) + columnSpacing;
        }
        return listView.width - Kirigami.Units.largeSpacing * 2 - used;
    }

    // The line being dragged, and the widths on both sides of it when the drag began.
    property string _draggedLeft: ""
    property int _dragLeftWidth: 0
    property int _dragRightWidth: 0

    /** A drag of the line right of the column `left` begins. */
    function beginColumnDrag(left: string) {
        _draggedLeft = left;
        _columnsAtDragStart = columnsShown;
        _dragLeftWidth = columnWidth(left);
        _dragRightWidth = columnWidth(columnRightOf(left));
    }

    /** The drag has ended: the columns that fit are worked out again. */
    function endColumnDrag() {
        _draggedLeft = "";
        _columnsAtDragStart = null;
    }

    /**
     * Moves the line right of the column `left` by `distance` pixels, to the
     * right when positive. The column on the left takes width from the one on
     * the right, or hands width to it: the line follows the pointer and the
     * other columns stay where they are. Neither column goes beyond its
     * limits, so the line stops there. During a drag the distance counts from
     * where the columns were when the drag began.
     */
    function moveColumnLine(left: string, distance: real) {
        const right = columnRightOf(left);
        if (right.length === 0)
            return;
        const fromStart = left === _draggedLeft;
        const leftWidth = fromStart ? _dragLeftWidth : columnWidth(left);
        const rightWidth = fromStart ? _dragRightWidth : columnWidth(right);
        const asFar = Math.max(Math.max(columnMin(left) - leftWidth, rightWidth - columnMax(right)),
            Math.min(Math.min(columnMax(left) - leftWidth, rightWidth - columnMin(right)), Math.round(distance)));
        if (asFar === 0)
            return;
        // Host has no width of its own: it takes what this leaves.
        if (left !== "host")
            ConnectionsView.setWidth(left, leftWidth + asFar);
        if (right !== "host")
            ConnectionsView.setWidth(right, rightWidth - asFar);
    }

    /**
     * Gives the column left of a line its default width back. The column on
     * the right takes what that frees, or gives what that takes.
     */
    function resetColumnLine(left: string) {
        moveColumnLine(left, columnDefault(left) - columnWidth(left));
    }

    /**
     * Hook of the headless self-test: where the line right of a column is,
     * counted across the page, once the layout has caught up with the widths;
     * -1 without such a column.
     */
    function smokeColumnLineX(name: string): real {
        const heads = headerRow.children;
        for (let i = 0; i < heads.length; ++i) {
            if (String(heads[i].objectName) === "header-" + name)
                return heads[i].mapToItem(page, heads[i].width, 0).x + columnSpacing / 2;
        }
        return -1;
    }

    /**
     * Hook of the headless self-test: "" when every column header sits exactly
     * over its column in the first row, and what is off otherwise.
     */
    function smokeColumnsAligned(): string {
        const first = listView.itemAtIndex(0);
        if (!first)
            return "there is no row";
        const cells = {};
        const items = first.contentItem.children;
        for (let i = 0; i < items.length; ++i) {
            const cell = items[i];
            if (cell.visible && String(cell.objectName).indexOf("cell-") === 0)
                cells[String(cell.objectName).slice(5)] = cell;
        }
        let report = "";
        const heads = headerRow.children;
        let headCount = 0;
        for (let i = 0; i < heads.length; ++i) {
            const head = heads[i];
            const name = String(head.objectName);
            if (!head.visible || name.indexOf("header-") !== 0)
                continue;
            headCount++;
            const id = name.slice(7);
            const cell = cells[id];
            if (!cell) {
                report += " no column under " + id;
                continue;
            }
            const offset = Math.abs(head.mapToItem(page, 0, 0).x - cell.mapToItem(page, 0, 0).x);
            if (offset > 0.5)
                report += " " + id + " off by " + offset.toFixed(1) + "px";
            if (Math.abs(head.width - cell.width) > 0.5)
                report += " " + id + " widths " + head.width + " and " + cell.width;
        }
        if (headCount !== columnsShown.length)
            report += " " + headCount + " headers for " + columnsShown.length + " columns";
        return report;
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

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // ---- Column headers ----
        Rectangle {
            id: tableHeader
            Layout.fillWidth: true
            implicitHeight: 30
            color: Kirigami.Theme.alternateBackgroundColor

            RowLayout {
                id: headerRow
                x: Kirigami.Units.largeSpacing
                y: 0
                height: parent.height
                // As wide as the content of the rows, so that each heading sits over its column.
                width: listView.width - Kirigami.Units.largeSpacing * 2
                spacing: page.columnSpacing

                Repeater {
                    model: page.columnsShown

                    delegate: Item {
                        id: headingCell
                        required property string modelData

                        readonly property bool isHost: modelData === "host"

                        objectName: "header-" + modelData
                        Layout.fillWidth: isHost
                        Layout.fillHeight: true
                        Layout.minimumWidth: isHost ? page.hostColumnMinWidth : 0
                        Layout.preferredWidth: isHost ? page.hostColumnMinWidth : page.columnWidth(modelData)

                        QQC2.Label {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: headingCell.modelData === "traffic" ? Text.AlignRight : Text.AlignLeft
                            font.bold: true
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            elide: Text.ElideRight
                            text: I18n.t(page.columnTitles[headingCell.modelData])
                        }

                        // The line between this heading and the next one, in the gap
                        // between the columns. There is none after the last column.
                        ColumnHandle {
                            id: line

                            readonly property string column: headingCell.modelData

                            visible: page.columnRightOf(column).length > 0
                            x: parent.width + page.columnSpacing / 2 - width / 2
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            onPressedChanged: {
                                if (line.pressed)
                                    page.beginColumnDrag(column);
                                else
                                    page.endColumnDrag();
                            }
                            onDragged: function (distance) {
                                page.moveColumnLine(column, distance);
                            }
                            onResetRequested: page.resetColumnLine(column)
                        }
                    }
                }

                // The rows end with the close button, which has no heading: leave it its place.
                Item {
                    visible: !page.showClosed
                    Layout.preferredWidth: page.closeColumnWidth
                }
            }
        }

        QQC2.ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true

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

                    readonly property string ruleText: modelData.rule
                        ? (modelData.rule + (modelData.rulePayload ? ("(" + modelData.rulePayload + ")") : ""))
                        : ""
                    // Shown under the host: the address the connection goes to or,
                    // when the table is too narrow for their columns, the rule and
                    // the chain.
                    readonly property string subtitle: {
                        const parts = [];
                        if (!page.columnShown("rule") && row.ruleText)
                            parts.push(row.ruleText);
                        if (!page.columnShown("chain") && row.modelData.chainsText)
                            parts.push(row.modelData.chainsText);
                        return parts.length > 0 ? parts.join("  ·  ") : String(row.modelData.destination || "");
                    }

                    width: listView.width
                    leftPadding: Kirigami.Units.largeSpacing
                    rightPadding: Kirigami.Units.largeSpacing
                    highlighted: page.selectedConnection !== null && page.selectedConnection.id === modelData.id
                    onClicked: {
                        page.selectedConnection = modelData;
                        detailSheet.open();
                    }

                    contentItem: RowLayout {
                        spacing: page.columnSpacing

                        // Network pill
                        Rectangle {
                            objectName: "cell-network"
                            visible: page.columnShown("network")
                            Layout.preferredWidth: page.columnWidth("network")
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

                        // Host
                        ColumnLayout {
                            objectName: "cell-host"
                            Layout.fillWidth: true
                            Layout.minimumWidth: page.hostColumnMinWidth
                            Layout.preferredWidth: page.hostColumnMinWidth
                            spacing: 2

                            CellLabel {
                                Layout.fillWidth: true
                                font.bold: true
                                text: row.modelData.host
                            }

                            CellLabel {
                                Layout.fillWidth: true
                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                color: Kirigami.Theme.disabledTextColor
                                text: row.subtitle
                            }
                        }

                        CellLabel {
                            objectName: "cell-rule"
                            visible: page.columnShown("rule")
                            Layout.preferredWidth: page.columnWidth("rule")
                            text: row.ruleText || "—"
                        }

                        CellLabel {
                            objectName: "cell-chain"
                            visible: page.columnShown("chain")
                            Layout.preferredWidth: page.columnWidth("chain")
                            text: row.modelData.chainsText || "—"
                        }

                        CellLabel {
                            objectName: "cell-process"
                            visible: page.columnShown("process")
                            Layout.preferredWidth: page.columnWidth("process")
                            color: row.modelData.process ? Kirigami.Theme.textColor : Kirigami.Theme.disabledTextColor
                            text: row.modelData.process || "—"
                        }

                        // Totals
                        ColumnLayout {
                            objectName: "cell-traffic"
                            Layout.preferredWidth: page.columnWidth("traffic")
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
                            objectName: "cell-close"
                            visible: !page.showClosed
                            Layout.preferredWidth: page.closeColumnWidth
                            icon.name: "window-close"
                            QQC2.ToolTip.visible: hovered
                            QQC2.ToolTip.text: I18n.t("kde.connections.closeConnection")
                            onClicked: ConnectionsStore.closeOne(row.modelData.id)
                        }
                    }
                }
            }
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
