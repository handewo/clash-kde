// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Connections page: a table with column headings whose widths the user drags.
 * In a narrow window its columns get narrower down to their minimums rather
 * than any of them disappearing, with active/closed tabs, network filter,
 * search, sort, pause, close one/all, clear closed, and a detail sheet.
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
    // Host takes the width the other columns leave. The others have a width
    // the user chooses by dragging the line between two headings. In a narrow
    // window the columns get narrower, each no further than its minimum, and
    // every column stays on show. Only when even the minimums do not fit does
    // the table scroll sideways.
    readonly property var columns: ["network", "host", "rule", "chain", "process", "traffic"]
    readonly property int columnSpacing: Kirigami.Units.smallSpacing
    readonly property int hostColumnMinWidth: 100
    readonly property int closeColumnWidth: 30
    readonly property var defaultColumnWidths: ConnectionsView.defaultWidths
    readonly property var minColumnWidths: ConnectionsView.minWidths
    readonly property var columnTitles: ({
        "network": "kde.connections.network",
        "host": "kde.connections.host",
        "rule": "kde.m4.colRule",
        "chain": "kde.m4.colChain",
        "process": "kde.connections.process",
        "traffic": "kde.m4.colTraffic"
    })

    /** What a row has besides its columns: the gaps, and the close button on the Active tab. */
    readonly property int rowFixedWidth: columnSpacing * (columns.length - 1)
        + (showClosed ? 0 : closeColumnWidth + columnSpacing)

    /** The width a row has for its columns, margins left out. */
    readonly property int rowInnerWidth: listView.width - Kirigami.Units.largeSpacing * 2

    /**
     * The widths of the columns in this window, worked out from the widths
     * chosen for them: `widths` for every column but Host, `host` for Host.
     * Host comes first: it takes what is left, down to its minimum. When that
     * is not enough, the other columns give up width in proportion to what
     * each can spare above its minimum. What is still missing then is
     * `overflow`: by that much the table is wider than the window, and scrolls.
     */
    readonly property var fitted: {
        const widths = {};
        const spare = {};
        let chosen = rowFixedWidth;
        let spareSum = 0;
        for (let i = 0; i < columns.length; ++i) {
            const name = columns[i];
            if (name === "host")
                continue;
            const wanted = ConnectionsView.width(name);
            widths[name] = wanted;
            chosen += wanted;
            spare[name] = wanted - minColumnWidths[name];
            spareSum += spare[name];
        }
        let host = rowInnerWidth - chosen;
        if (host >= hostColumnMinWidth)
            return { "host": host, "widths": widths, "overflow": 0 };

        host = hostColumnMinWidth;
        const missing = chosen + host - rowInnerWidth;
        const given = Math.min(missing, spareSum);
        if (given > 0) {
            // Each column gives its share, rounded down; the pixels that the
            // rounding leaves go, one each, to the columns with the largest
            // remainder, so that exactly `given` is given.
            const remainders = [];
            let handed = 0;
            for (const name in widths) {
                const share = spare[name] * given / spareSum;
                const whole = Math.floor(share);
                widths[name] -= whole;
                handed += whole;
                remainders.push([share - whole, name]);
            }
            remainders.sort(function (a, b) {
                return b[0] - a[0];
            });
            for (let i = 0; i < given - handed; ++i)
                widths[remainders[i][1]] -= 1;
        }
        let total = rowFixedWidth + host;
        for (const name in widths)
            total += widths[name];
        return { "host": host, "widths": widths, "overflow": total - rowInnerWidth };
    }

    /**
     * The width of a row, margins included: that of the list, plus what the
     * columns need beyond it, by which the list then scrolls sideways.
     */
    readonly property int tableWidth: listView.width + fitted.overflow

    /**
     * The narrowest the table can get: every column but Host at its minimum,
     * and Host at its own. By that much the table is wider than the list even
     * when the list has all of the scroll view's width.
     */
    readonly property int narrowestTableWidth: {
        let total = rowFixedWidth + hostColumnMinWidth + Kirigami.Units.largeSpacing * 2;
        for (const name in minColumnWidths)
            total += minColumnWidths[name];
        return total;
    }

    /**
     * The width the vertical scroll bar takes from the list when it shows: what
     * the scroll view keeps at its sides beyond the frame's own padding.
     */
    readonly property real _verticalBarWidth: scrollView.leftPadding + scrollView.rightPadding
        - ((scrollView.background && scrollView.background.visible)
            ? scrollView.background.leftPadding + scrollView.background.rightPadding : 0)

    /**
     * Whether the page reads from the right, as it does in Arabic and Persian:
     * the table then starts at its right edge, with the Network column there.
     */
    readonly property bool fromTheRight: page.mirrored

    /**
     * How far the table is scrolled from where it starts, towards its end.
     * The horizontal scroll bar of the table is the table's own (the scroll
     * view's is switched off, below). The bar and the list set each other's
     * position; `_settingScroll` keeps the one from setting the other back
     * while it is being set.
     *
     * A list is laid out from the left whatever direction the page reads in,
     * and starts at the left end of its rows. Where the page reads from the
     * right the rows start at their right end, so the list is held where that
     * end is on show, and the way is counted from there: `contentX` is then
     * the whole overflow, and reaches 0 at the end of the table.
     */
    property bool _settingScroll: false
    property real _scrolled: 0

    readonly property Connections _scrollFollow: Connections {
        target: listView
        function onContentXChanged() {
            // The user moved the list.
            if (fromTheRight && !_settingScroll)
                _scrolled = Math.max(0, Math.min(fitted.overflow, fitted.overflow - listView.contentX));
            page.followTableScroll();
        }
    }

    readonly property Connections _overflowFollow: Connections {
        target: page
        function onFittedChanged() {
            // However the window changed, the table stays as far on from where it starts as it was.
            if (fromTheRight)
                page.scrollTo(_scrolled);
            page.followTableScroll();
        }
    }

    function tableScrolled(): real {
        return fromTheRight ? _scrolled : listView.contentX;
    }

    /** Scrolls the table `x` pixels on from where it starts, no further than its end. */
    function scrollTo(x: real) {
        _settingScroll = true;
        const wanted = Math.max(0, Math.min(fitted.overflow, x));
        _scrolled = wanted;
        listView.contentX = fromTheRight ? fitted.overflow - wanted : wanted;
        putScrollBar(wanted / Math.max(1, fitted.overflow));
        _settingScroll = false;
    }

    /**
     * Puts the scroll bar's handle `along` of its way from where the table
     * starts. The bar draws its handle from its left edge, whatever the page
     * does: where the table starts at the right, the handle starts there too.
     */
    function putScrollBar(along: real) {
        tableScrollBar.position = (fromTheRight ? 1 - along : along) * (1 - tableScrollBar.size);
    }

    /** Puts the scroll bar where the list is scrolled to. */
    function followTableScroll() {
        if (_settingScroll)
            return;
        _settingScroll = true;
        putScrollBar(Math.max(0, Math.min(1, tableScrolled() / Math.max(1, fitted.overflow))));
        _settingScroll = false;
    }

    /** Scrolls the list to where the user has put the scroll bar. */
    function followScrollBar() {
        if (_settingScroll)
            return;
        const along = tableScrollBar.position / (1 - tableScrollBar.size);
        page.scrollTo((fromTheRight ? 1 - along : along) * fitted.overflow);
    }

    /** The column to the right of the given one: "" after the last one. */
    function columnRightOf(name: string): string {
        const at = columns.indexOf(name);
        return (at >= 0 && at + 1 < columns.length) ? columns[at + 1] : "";
    }

    /** How wide a column is in this window. */
    function columnWidth(name: string): int {
        return name === "host" ? fitted.host : fitted.widths[name];
    }

    function columnMin(name: string): int {
        return name === "host" ? hostColumnMinWidth : minColumnWidths[name];
    }

    function columnDefault(name: string): int {
        return name === "host" ? hostColumnMinWidth : defaultColumnWidths[name];
    }

    /** Whether a column is narrower in this window than the width chosen for it. */
    function columnIsSqueezed(name: string): bool {
        return name !== "host" && columnWidth(name) < ConnectionsView.width(name);
    }

    /**
     * Makes the widths on show the chosen ones, for every column. Done before
     * a line moves while columns are squeezed: they then keep the widths the
     * drag starts from instead of springing back to their wider ones.
     */
    function keepShownWidths() {
        const shown = {};
        for (let i = 0; i < columns.length; ++i) {
            const name = columns[i];
            if (columnIsSqueezed(name))
                shown[name] = columnWidth(name);
        }
        for (const name in shown)
            ConnectionsView.setWidth(name, shown[name]);
    }

    // The line being dragged, and the widths on both sides of it when the drag began.
    property string _draggedLeft: ""
    property int _dragLeftWidth: 0
    property int _dragRightWidth: 0

    /** A drag of the line right of the column `left` begins. */
    function beginColumnDrag(left: string) {
        _draggedLeft = left;
        _dragLeftWidth = columnWidth(left);
        _dragRightWidth = columnWidth(columnRightOf(left));
    }

    /** The drag has ended. */
    function endColumnDrag() {
        _draggedLeft = "";
    }

    /**
     * Moves the line right of the column `left` by `distance` pixels, to the
     * right when positive. The column on the left takes width from the one on
     * the right, or hands width to it: the line follows the pointer and the
     * other columns stay where they are. Neither column goes below its
     * minimum, so the line stops there. During a drag the distance counts
     * from where the columns were when the drag began.
     */
    function moveColumnLine(left: string, distance: real) {
        const right = columnRightOf(left);
        if (right.length === 0)
            return;
        const fromStart = left === _draggedLeft;
        const leftWidth = fromStart ? _dragLeftWidth : columnWidth(left);
        const rightWidth = fromStart ? _dragRightWidth : columnWidth(right);
        // The column on the left cannot go below its minimum, nor can the one on
        // the right, so the line stops where either of them reaches it.
        const asFar = Math.max(columnMin(left) - leftWidth,
            Math.min(rightWidth - columnMin(right), Math.round(distance)));
        if (asFar === 0)
            return;
        keepShownWidths();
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
     * Hook of the headless self-test: where the line right of a column is, the
     * line the user drags, counted across the page; -1 without such a column.
     */
    function smokeColumnLineX(name: string): real {
        const handle = _columnLine(name);
        return handle ? handle.mapToItem(page, handle.width / 2, 0).x : -1;
    }

    /** The line the user drags right of the column `name`; null without one. */
    function _columnLine(name: string): Item {
        const heads = headerRow.children;
        for (let i = 0; i < heads.length; ++i) {
            if (String(heads[i].objectName) !== "header-" + name)
                continue;
            const parts = heads[i].children;
            for (let j = 0; j < parts.length; ++j) {
                if (String(parts[j].objectName) === "line-" + name)
                    return parts[j];
            }
        }
        return null;
    }

    /**
     * Hook of the headless self-test: drags the line right of the column `name`
     * the way the user does, through the line itself: it reports the pointer's
     * way, to the right when positive.
     */
    function smokeDragColumnLine(name: string, distance: real) {
        const handle = _columnLine(name);
        if (handle)
            handle.dragged(distance);
    }

    /**
     * Hook of the headless self-test: whether a column's heading is on show,
     * whole, in the part of the table the list gives to see.
     */
    function smokeColumnOnShow(name: string): bool {
        const heads = headerRow.children;
        for (let i = 0; i < heads.length; ++i) {
            if (String(heads[i].objectName) !== "header-" + name)
                continue;
            const x = heads[i].mapToItem(listView, 0, 0).x;
            return x >= -0.5 && x + heads[i].width <= listView.width + 0.5;
        }
        return false;
    }

    /**
     * Hook of the headless self-test: how far the scroll bar's handle is along
     * its way from where the table starts, its left edge or, when the page
     * reads from the right, its right edge.
     */
    function smokeScrollBarFromStart(): real {
        const along = tableScrollBar.position / (1 - tableScrollBar.size);
        return fromTheRight ? 1 - along : along;
    }

    /** Hook of the headless self-test: puts the scroll bar's handle at `along` of its way from where the table starts. */
    function smokePutScrollBar(along: real) {
        page.putScrollBar(along);
    }

    /**
     * Hook of the headless self-test: where the scroll bar's handle lies, from
     * the left end of the bar inside its padding; how long it is and how long
     * that bar is, which is the handle's way; and how far the table is scrolled
     * from where it starts.
     */
    function smokeScrollBarHandle(): var {
        const handle = tableScrollBar.contentItem;
        return {
            "x": handle ? handle.mapToItem(tableScrollBar, 0, 0).x - tableScrollBar.leftPadding : -1,
            "width": handle ? handle.width : 0,
            "barWidth": tableScrollBar.width - tableScrollBar.leftPadding - tableScrollBar.rightPadding,
            "along": smokeScrollBarFromStart()
        };
    }

    /** Hook of the headless self-test: whether the page reads from the right. */
    function smokeFromTheRight(): bool {
        return fromTheRight;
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
        if (headCount !== columns.length)
            report += " " + headCount + " headings for " + columns.length + " columns";
        return report;
    }

    /** Hook of the headless self-test: scrolls the table sideways by `x` pixels from where it starts. */
    function smokeScrollTable(x: int) {
        page.scrollTo(x);
    }

    /** Hook of the headless self-test: how far the table is scrolled sideways from where it starts. */
    function smokeTableScrollX(): real {
        return tableScrolled();
    }

    /** Hook of the headless self-test: the width of the list, the window's part of the table. */
    function smokeListWidth(): real {
        return listView.width;
    }

    /** Hook of the headless self-test: by how much the table is wider than the window. */
    function smokeTableOverflow(): int {
        return fitted.overflow;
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
            clip: true
            color: Kirigami.Theme.alternateBackgroundColor

            RowLayout {
                id: headerRow
                // As wide as the content of the rows, so that each heading sits over
                // its column, and scrolled sideways with them when the table is too wide.
                // The rows start at the left edge of the list, or at its right edge when
                // the page reads from the right (the vertical scroll bar lies to the
                // left of the list there), and move with the scroll from there.
                x: page.fromTheRight
                    ? listView.mapToItem(tableHeader, listView.width, 0).x - Kirigami.Units.largeSpacing - width + page.tableScrolled()
                    : Kirigami.Units.largeSpacing - page.tableScrolled()
                y: 0
                height: parent.height
                // Without the margins the rows have on either side.
                width: page.tableWidth - Kirigami.Units.largeSpacing * 2
                spacing: page.columnSpacing

                Repeater {
                    model: page.columns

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
                            // Traffic ends its column; the others start theirs, from the side the page starts from.
                            horizontalAlignment: (headingCell.modelData === "traffic") !== page.fromTheRight ? Text.AlignRight : Text.AlignLeft
                            font.bold: true
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            elide: Text.ElideRight
                            text: I18n.t(page.columnTitles[headingCell.modelData])
                        }

                        // The line between this heading and the next one, in the gap
                        // between the columns: after it, or before it when the page
                        // reads from the right. There is none after the last column.
                        ColumnHandle {
                            id: line

                            objectName: "line-" + headingCell.modelData

                            readonly property string column: headingCell.modelData

                            visible: page.columnRightOf(column).length > 0
                            x: page.fromTheRight ? -page.columnSpacing / 2 - width / 2
                                : parent.width + page.columnSpacing / 2 - width / 2
                            anchors.top: parent.top
                            anchors.bottom: parent.bottom
                            onPressedChanged: {
                                if (line.pressed)
                                    page.beginColumnDrag(column);
                                else
                                    page.endColumnDrag();
                            }
                            onDragged: function (distance) {
                                // The column is on the line's right when the page reads from the right.
                                page.moveColumnLine(column, page.fromTheRight ? -distance : distance);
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
            id: scrollView
            Layout.fillWidth: true
            Layout.fillHeight: true
            // No horizontal scroll bar of the scroll view's own: it took the place
            // of the last rows, which made the vertical scroll bar necessary, whose
            // room made the columns overflow, which kept it. Once both had appeared,
            // as they could while a page began small, the columns stayed at their
            // narrowest although the window had room for them. The table's own bar
            // lies over the rows instead.
            QQC2.ScrollBar.horizontal.policy: QQC2.ScrollBar.AlwaysOff

            ListView {
                id: listView
                clip: true
                model: page.filteredConnections
                contentWidth: page.tableWidth
                // The horizontal scroll bar lies over the last rows: where it shows
                // and the rows run under it, the last row gets its height at the end,
                // so that it can scroll clear of it. Not where the table overflows only
                // because of the vertical scroll bar: that room would keep the
                // vertical bar, and with it the overflow, for good.
                bottomMargin: (page.fitted.overflow > 0 && page.narrowestTableWidth > listView.width + page._verticalBarWidth)
                    ? tableScrollBar.implicitHeight
                    : 0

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
                    // Shown under the host: the address the connection goes to.
                    readonly property string subtitle: String(row.modelData.destination || "")

                    width: page.tableWidth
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
                            Layout.preferredWidth: page.columnWidth("rule")
                            text: row.ruleText || "—"
                        }

                        CellLabel {
                            objectName: "cell-chain"
                            Layout.preferredWidth: page.columnWidth("chain")
                            text: row.modelData.chainsText || "—"
                        }

                        CellLabel {
                            objectName: "cell-process"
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
                                Layout.alignment: Qt.AlignTrailing
                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                color: Kirigami.Theme.highlightColor
                                text: "↓ " + Traffic.formatBytes(row.modelData.download)
                            }

                            QQC2.Label {
                                Layout.alignment: Qt.AlignTrailing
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

            // The table's horizontal scroll bar, over the last rows of the list.
            QQC2.ScrollBar {
                id: tableScrollBar

                parent: scrollView
                z: 1
                orientation: Qt.Horizontal
                visible: size < 1
                x: scrollView.leftPadding
                y: scrollView.height - scrollView.bottomPadding - height
                width: scrollView.availableWidth
                size: listView.width / page.tableWidth
                snapMode: QQC2.ScrollBar.NoSnap
                active: pressed || hovered || listView.movingHorizontally

                onPositionChanged: page.followScrollBar()
                onSizeChanged: page.followTableScroll()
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
