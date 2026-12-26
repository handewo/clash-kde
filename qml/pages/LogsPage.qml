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
 * KSystemLog-style Logs page: sticky resizable table columns (Date, Level,
 * Message), level filter, search, pause/resume, sort toggle, row selection,
 * right-click copy, clear, and open logs directory.
 */
Kirigami.Page {
    id: page

    title: I18n.t("kde.nav.logs")
    padding: 0

    property string levelFilter: "all" // "all" | "debug" | "info" | "warning" | "error"
    property string searchText: ""
    property bool newestFirst: true
    property int selectedSeq: -1

    property int dateColWidth: 168
    property int levelColWidth: 96
    readonly property int minDateColWidth: 110
    readonly property int maxDateColWidth: 280
    readonly property int minLevelColWidth: 74
    readonly property int maxLevelColWidth: 160

    /**
     * Whether the page reads from the right, as it does in Arabic and Persian.
     * The table then starts at its right edge, with the time column there, and
     * its parts are placed from that side.
     */
    readonly property bool fromTheRight: page.mirrored

    /**
     * Where the line after the column `name` ("time" or "level") lies, counted
     * across the table: at the end of that column, from the side the table
     * starts from.
     */
    function columnLineX(name: string): real {
        const fromStart = name === "time" ? dateColWidth : dateColWidth + levelColWidth;
        return fromTheRight ? tableHeader.width - fromStart : fromStart;
    }

    /**
     * Where a part of the table `width` wide lies that has the columns before
     * it, `fromStart` pixels in all, to its side where the table starts: at
     * its left, or at its right where the page reads from there.
     */
    function tableX(fromStart: real, width: real): real {
        return fromTheRight ? tableHeader.width - fromStart - width : fromStart;
    }

    /**
     * How wide the column `name` ("time" or "level") is after the line between
     * it and the column after it was dragged `way` pixels to the right, from a
     * drag that began with the column `startWidth` wide. A column lies against
     * the side the table starts from, so it grows when the line is dragged
     * away from that side; it keeps to its limits.
     */
    function columnDragged(name: string, startWidth: int, way: real): int {
        const grown = Math.round(startWidth + (fromTheRight ? -way : way));
        if (name === "time")
            return Math.max(minDateColWidth, Math.min(maxDateColWidth, grown));
        return Math.max(minLevelColWidth, Math.min(maxLevelColWidth, grown));
    }

    Settings {
        id: logColSettings
        category: "logsColumns"
        property int savedDateWidth: 168
        property int savedLevelWidth: 96
    }

    Component.onCompleted: {
        dateColWidth = Math.max(minDateColWidth, Math.min(maxDateColWidth, Number(logColSettings.savedDateWidth || 168)));
        levelColWidth = Math.max(minLevelColWidth, Math.min(maxLevelColWidth, Number(logColSettings.savedLevelWidth || 96)));
        Logs.start(levelFilter === "all" ? "debug" : levelFilter);
    }

    function _saveColumnWidths() {
        logColSettings.savedDateWidth = Math.round(dateColWidth);
        logColSettings.savedLevelWidth = Math.round(levelColWidth);
    }

    function copyEntry(entry: var) {
        if (!entry)
            return;
        clipboardHelper.text = entry.time + "\t" + String(entry.level || "").toUpperCase() + "\t" + entry.payload;
        clipboardHelper.selectAll();
        clipboardHelper.copy();
    }

    TextEdit {
        id: clipboardHelper
        visible: false
    }

    readonly property Connections _runStateWatch: Connections {
        target: RunState
        function onCoreRunningChanged() {
            if (RunState.coreRunning)
                Logs.start(page.levelFilter === "all" ? "debug" : page.levelFilter);
            else
                Logs.stop();
        }
    }

    readonly property var filteredLogs: {
        const list = Logs.entries;
        if (!Array.isArray(list))
            return [];
        const needle = searchText.trim().toLowerCase();
        const out = list.filter(function (entry) {
            if (!entry)
                return false;
            if (levelFilter !== "all" && entry.level !== levelFilter)
                return false;
            if (needle.length > 0) {
                const hay = (entry.time + " " + entry.level + " " + entry.payload).toLowerCase();
                if (hay.indexOf(needle) < 0)
                    return false;
            }
            return true;
        });
        return newestFirst ? out.slice().reverse() : out;
    }

    function levelColor(level: string): color {
        switch (level) {
        case "error":
            return Kirigami.Theme.negativeTextColor;
        case "warning":
            return Kirigami.Theme.neutralTextColor;
        case "debug":
            return Kirigami.Theme.disabledTextColor;
        default:
            return Kirigami.Theme.textColor;
        }
    }

    function levelLabel(level: string): string {
        switch (level) {
        case "error":
            return I18n.t("kde.logs.levelError");
        case "warning":
            return I18n.t("kde.logs.levelWarning");
        case "debug":
            return I18n.t("kde.logs.levelDebug");
        default:
            return I18n.t("kde.logs.levelInfo");
        }
    }

    actions: [
        Kirigami.Action {
            text: Logs.paused ? I18n.t("kde.logs.resume") : I18n.t("kde.logs.pause")
            icon.name: Logs.paused ? "media-playback-start" : "media-playback-pause"
            onTriggered: Logs.togglePause()
        },
        Kirigami.Action {
            text: page.newestFirst ? I18n.t("kde.logs.newestFirst") : I18n.t("kde.logs.oldestFirst")
            icon.name: page.newestFirst ? "view-sort-descending" : "view-sort-ascending"
            onTriggered: page.newestFirst = !page.newestFirst
        },
        Kirigami.Action {
            text: I18n.t("kde.logs.clear")
            icon.name: "edit-clear-all"
            enabled: Logs.entries.length > 0
            onTriggered: Logs.clear()
        },
        Kirigami.Action {
            text: I18n.t("kde.logs.openFolder")
            icon.name: "folder-open"
            onTriggered: Api.openLogsDir().catch(function () {})
        }
    ]

    // The level buttons move below the search field once the bar is too
    // narrow for both side by side. They are measured on one line: a Flow
    // tells the width of the lines it is on now, and once its buttons had
    // wrapped that made the bar think there was room beside the field again.
    readonly property int toolbarRows: {
        const gap = toolbarLayout.columnSpacing;
        const needed = filterField.Layout.minimumWidth + levelGroupNeeded + gap * 2;
        return toolbarLayout.width >= needed ? 1 : 2;
    }

    /** The width the level buttons take together on one line. */
    readonly property real levelGroupNeeded: {
        const buttons = levelGroupButtons();
        let total = levelGroup.spacing * (buttons.length - 1);
        for (let i = 0; i < buttons.length; ++i)
            total += buttons[i].implicitWidth;
        return Math.max(0, total);
    }

    /** How much of the bar the level buttons may take: all of it on their own line, the rest otherwise. */
    readonly property real levelGroupRoom: toolbarLayout.width
        - (toolbarRows === 1 ? filterField.Layout.minimumWidth + toolbarLayout.columnSpacing * 2 : 0)

    function levelGroupButtons() {
        const buttons = [];
        const items = levelGroup.children;
        for (let i = 0; i < items.length; ++i) {
            if (items[i] instanceof QQC2.ToolButton)
                buttons.push(items[i]);
        }
        return buttons;
    }

    /** Hook of the headless self-test (`--smoke`): whether the page reads from the right. */
    function smokeFromTheRight(): bool {
        return fromTheRight;
    }

    /**
     * Hook of the headless self-test: "" when every column of the table sits
     * under its heading in the first row, and what is off otherwise.
     */
    function smokeColumnsAligned(): string {
        const first = logList.itemAtIndex(0);
        if (!first)
            return "there is no row";
        const heads = [dateHeaderCell, levelHeaderCell, messageHeaderCell];
        let report = "";
        for (let i = 0; i < heads.length; ++i) {
            const head = heads[i];
            const wanted = "cell-" + String(head.objectName).slice(7);
            let cell = null;
            for (let j = 0; j < first.children.length; ++j) {
                if (String(first.children[j].objectName) === wanted)
                    cell = first.children[j];
            }
            if (!cell) {
                report += " no column under " + wanted;
                continue;
            }
            const name = wanted.slice(5);
            const offset = Math.abs(head.mapToItem(page, 0, 0).x - cell.mapToItem(page, 0, 0).x);
            if (offset > 0.5)
                report += " " + name + " off by " + offset.toFixed(1) + "px";
            if (Math.abs(head.width - cell.width) > 0.5)
                report += " " + name + " widths " + head.width + " and " + cell.width;
        }
        return report;
    }

    /**
     * Hook of the headless self-test: where the line right of the column `name`
     * ("time" or "level") lies, in the middle of the part that is dragged,
     * counted across the page; -1 without such a column.
     */
    function smokeColumnLineX(name: string): real {
        const handle = name === "time" ? dateResize : (name === "level" ? levelResize : null);
        return handle ? handle.mapToItem(page, handle.width / 2, 0).x : -1;
    }

    /**
     * Hook of the headless self-test: drags the line right of the column `name`
     * `way` pixels, to the right when positive, as dragging the handle does,
     * and leaves the columns as that puts them.
     */
    function smokeDragColumnLine(name: string, way: real) {
        if (name === "time")
            dateColWidth = columnDragged("time", dateColWidth, way);
        else if (name === "level")
            levelColWidth = columnDragged("level", levelColWidth, way);
    }

    // Hook of the headless self-test (`--smoke`): how the filter bar is laid out.
    function smokeBarShape() {
        const buttons = levelGroupButtons();
        const line = buttons.length > 0 ? buttons[0].height : 0;
        // The lines the buttons lie on, from where they lie: the group itself is
        // as high as the row it is in, which is as high as the search field.
        let top = Infinity;
        let bottom = -Infinity;
        for (let i = 0; i < buttons.length; ++i) {
            top = Math.min(top, buttons[i].y);
            bottom = Math.max(bottom, buttons[i].y);
        }
        const lines = buttons.length > 0 && line > 0 ? Math.round((bottom - top) / line) + 1 : 0;
        return {
            "rows": toolbarRows,
            "bar": toolbarLayout.width,
            "field": filterField.width,
            "x": levelGroup.x,
            "width": levelGroup.width,
            "lines": lines,
            "text": toolbarRows + " row(s), field " + Math.round(filterField.width) + " of " + Math.round(toolbarLayout.width)
                + " px, levels " + Math.round(levelGroup.width) + " px wide at x " + Math.round(levelGroup.x) + " on " + lines + " line(s)",
            // For when it is not laid out as it should be: what the buttons ask for and what they got.
            "sizes": "needs " + levelGroupNeeded.toFixed(1) + " px; each asks for and gets "
                + buttons.map(function (button) { return button.implicitWidth.toFixed(1) + "/" + button.width.toFixed(1); }).join(" ")
                + "; group " + levelGroup.width.toFixed(1) + " of " + levelGroup.Layout.minimumWidth.toFixed(1) + ".." + levelGroup.Layout.maximumWidth.toFixed(1)
        };
    }

    header: QQC2.ToolBar {
        contentItem: GridLayout {
            id: toolbarLayout
            columns: page.toolbarRows === 1 ? 3 : 1
            columnSpacing: Kirigami.Units.smallSpacing
            rowSpacing: Kirigami.Units.smallSpacing

            Kirigami.SearchField {
                id: filterField
                Layout.row: 0
                Layout.column: 0
                Layout.fillWidth: true
                Layout.minimumWidth: 120
                Layout.maximumWidth: 360
                placeholderText: I18n.t("kde.logs.searchPlaceholder")
                text: page.searchText
                onTextChanged: page.searchText = text
            }

            Item {
                visible: page.toolbarRows === 1
                Layout.fillWidth: true
                Layout.row: 0
                Layout.column: 1
            }

            // Log levels. On their own line they wrap onto another when even
            // that is narrower than the five of them, as it is for a language
            // with long words for them (Russian, Spanish).
            Flow {
                id: levelGroup
                Layout.row: page.toolbarRows - 1
                Layout.column: page.toolbarRows === 1 ? 2 : 0
                Layout.fillHeight: true
                // Beside the field the five keep the width of one line: the bar
                // has room for it, so no layout needs to make them wrap there.
                Layout.minimumWidth: page.toolbarRows === 1 ? page.levelGroupNeeded : 0
                Layout.preferredWidth: Math.min(page.levelGroupNeeded, page.levelGroupRoom)
                Layout.alignment: Qt.AlignLeading
                spacing: 2

                // Invisible, so that the flow does not lay its buttons out
                // around an empty item.
                Repeater {
                    visible: false

                    model: [
                        { "id": "all", "key": "kde.logs.levelAll" },
                        { "id": "debug", "key": "kde.logs.levelDebug" },
                        { "id": "info", "key": "kde.logs.levelInfo" },
                        { "id": "warning", "key": "kde.logs.levelWarning" },
                        { "id": "error", "key": "kde.logs.levelError" }
                    ]
                    delegate: QQC2.ToolButton {
                        required property var modelData
                        text: I18n.t(modelData.key)
                        checkable: true
                        autoExclusive: true
                        checked: page.levelFilter === modelData.id
                        onClicked: {
                            page.levelFilter = modelData.id;
                            Logs.start(modelData.id === "all" ? "debug" : modelData.id);
                        }
                    }
                }
            }
        }
    }

    // ---- KSystemLog-style column header bar ----
    // Over the list, as wide as it is and where it lies: a vertical scroll bar takes from the list what it keeps at a side of the page.
    // The list's own place is read, so that this follows when the bar shows.
    Rectangle {
        id: tableHeader
        anchors.top: parent.top
        x: logList.x
        width: logList.width
        height: 30
        z: 5
        color: Kirigami.Theme.alternateBackgroundColor

        // Date column header (click to flip newest/oldest)
        Item {
            id: dateHeaderCell
            objectName: "header-time"
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            x: page.tableX(0, width)
            width: page.dateColWidth
            clip: true

            RowLayout {
                anchors.fill: parent
                // The wider gap where the text starts, the narrower at the line after the column.
                anchors.leftMargin: page.fromTheRight ? Kirigami.Units.smallSpacing : Kirigami.Units.largeSpacing
                anchors.rightMargin: page.fromTheRight ? Kirigami.Units.largeSpacing : Kirigami.Units.smallSpacing
                spacing: 4

                QQC2.Label {
                    Layout.fillWidth: true
                    font.bold: true
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    elide: Text.ElideRight
                    text: I18n.t("kde.logs.colTime")
                }

                Kirigami.Icon {
                    Layout.preferredWidth: 12
                    Layout.preferredHeight: 12
                    source: page.newestFirst ? "arrow-down" : "arrow-up"
                }
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: page.newestFirst = !page.newestFirst
            }
        }

        // Level column header
        Item {
            id: levelHeaderCell
            objectName: "header-level"
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            x: page.tableX(page.dateColWidth, width)
            width: page.levelColWidth
            clip: true

            QQC2.Label {
                anchors.fill: parent
                anchors.leftMargin: page.fromTheRight ? Kirigami.Units.smallSpacing : Kirigami.Units.mediumSpacing
                anchors.rightMargin: page.fromTheRight ? Kirigami.Units.mediumSpacing : Kirigami.Units.smallSpacing
                verticalAlignment: Text.AlignVCenter
                font.bold: true
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                elide: Text.ElideRight
                text: I18n.t("kde.logs.colLevel")
            }
        }

        // Message column header
        Item {
            id: messageHeaderCell
            objectName: "header-message"
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            // After the other two columns, from the side the table starts from.
            anchors.leftMargin: page.fromTheRight ? 0 : page.dateColWidth + page.levelColWidth
            anchors.right: parent.right
            anchors.rightMargin: page.fromTheRight ? page.dateColWidth + page.levelColWidth : 0
            clip: true

            QQC2.Label {
                anchors.fill: parent
                anchors.leftMargin: page.fromTheRight ? Kirigami.Units.largeSpacing : Kirigami.Units.mediumSpacing
                anchors.rightMargin: page.fromTheRight ? Kirigami.Units.mediumSpacing : Kirigami.Units.largeSpacing
                verticalAlignment: Text.AlignVCenter
                font.bold: true
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                elide: Text.ElideRight
                text: I18n.t("kde.logs.colMessage")
            }
        }

        // Resize handle 1: between Date and Level
        MouseArea {
            id: dateResize
            x: page.columnLineX("time") - width / 2
            width: 6
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            z: 10
            hoverEnabled: true
            cursorShape: Qt.SplitHCursor

            property real startX: 0
            property int startWidth: 168

            onPressed: function (mouse) {
                startX = mapToItem(tableHeader, mouse.x, 0).x;
                startWidth = page.dateColWidth;
            }
            onPositionChanged: function (mouse) {
                if (!pressed)
                    return;
                const curX = mapToItem(tableHeader, mouse.x, 0).x;
                page.dateColWidth = page.columnDragged("time", startWidth, curX - startX);
            }
            onReleased: page._saveColumnWidths()

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: (dateResize.containsMouse || dateResize.pressed) ? 2 : 1
                color: (dateResize.containsMouse || dateResize.pressed)
                    ? Kirigami.Theme.highlightColor
                    : Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.16)
            }
        }

        // Resize handle 2: between Level and Message
        MouseArea {
            id: levelResize
            x: page.columnLineX("level") - width / 2
            width: 6
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            z: 10
            hoverEnabled: true
            cursorShape: Qt.SplitHCursor

            property real startX: 0
            property int startWidth: 96

            onPressed: function (mouse) {
                startX = mapToItem(tableHeader, mouse.x, 0).x;
                startWidth = page.levelColWidth;
            }
            onPositionChanged: function (mouse) {
                if (!pressed)
                    return;
                const curX = mapToItem(tableHeader, mouse.x, 0).x;
                page.levelColWidth = page.columnDragged("level", startWidth, curX - startX);
            }
            onReleased: page._saveColumnWidths()

            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: (levelResize.containsMouse || levelResize.pressed) ? 2 : 1
                color: (levelResize.containsMouse || levelResize.pressed)
                    ? Kirigami.Theme.highlightColor
                    : Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.16)
            }
        }

        // Header bottom divider
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 1
            color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.18)
        }
    }

    // ---- Table Body ----
    QQC2.ScrollView {
        anchors.top: tableHeader.bottom
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right

        ListView {
            id: logList
            clip: true
            model: page.filteredLogs

            Kirigami.PlaceholderMessage {
                anchors.centerIn: parent
                width: parent.width - (Kirigami.Units.largeSpacing * 4)
                visible: logList.count === 0
                icon.name: "folder-text"
                text: I18n.t("kde.logs.noLogs")
                explanation: I18n.t("kde.logs.noLogsHint")
            }

            delegate: Rectangle {
                id: logRow
                required property var modelData
                required property int index
                readonly property bool isSelected: page.selectedSeq === modelData.seq

                width: logList.width
                implicitHeight: Math.max(28, messageLabel.implicitHeight + 10)
                color: isSelected
                    ? Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, 0.18)
                    : (index % 2 === 1
                        ? Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.03)
                        : "transparent")

                TapHandler {
                    acceptedButtons: Qt.LeftButton
                    onTapped: page.selectedSeq = logRow.modelData.seq
                    onDoubleTapped: page.copyEntry(logRow.modelData)
                }

                TapHandler {
                    acceptedButtons: Qt.RightButton
                    onTapped: {
                        page.selectedSeq = logRow.modelData.seq;
                        rowMenu.popup();
                    }
                }

                QQC2.Menu {
                    id: rowMenu
                    QQC2.MenuItem {
                        text: I18n.t("kde.logs.copyLine")
                        icon.name: "edit-copy"
                        onTriggered: page.copyEntry(logRow.modelData)
                    }
                }

                // The cells as the header's: from the side the table starts from.
                // Column 1: Date / Time (strictly clipped to dateColWidth)
                Item {
                    objectName: "cell-time"
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    x: page.tableX(0, width)
                    width: page.dateColWidth
                    clip: true

                    QQC2.Label {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.leftMargin: page.fromTheRight ? Kirigami.Units.smallSpacing : Kirigami.Units.largeSpacing
                        anchors.rightMargin: page.fromTheRight ? Kirigami.Units.largeSpacing : Kirigami.Units.smallSpacing
                        anchors.topMargin: 5
                        font.family: "monospace"
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        color: Kirigami.Theme.disabledTextColor
                        elide: Text.ElideRight
                        text: logRow.modelData.time
                    }

                    // The line after the column, towards the one that follows it.
                    Rectangle {
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        x: page.fromTheRight ? 0 : parent.width - width
                        width: 1
                        color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.08)
                    }
                }

                // Column 2: Level (strictly clipped to levelColWidth)
                Item {
                    objectName: "cell-level"
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    x: page.tableX(page.dateColWidth, width)
                    width: page.levelColWidth
                    clip: true

                    QQC2.Label {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.leftMargin: page.fromTheRight ? Kirigami.Units.smallSpacing : Kirigami.Units.mediumSpacing
                        anchors.rightMargin: page.fromTheRight ? Kirigami.Units.mediumSpacing : Kirigami.Units.smallSpacing
                        anchors.topMargin: 5
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        font.bold: logRow.modelData.level === "error" || logRow.modelData.level === "warning"
                        color: page.levelColor(logRow.modelData.level)
                        elide: Text.ElideRight
                        text: page.levelLabel(logRow.modelData.level)
                    }

                    // The line after the column, towards the one that follows it.
                    Rectangle {
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        x: page.fromTheRight ? 0 : parent.width - width
                        width: 1
                        color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.08)
                    }
                }

                // Column 3: Message (fills remaining width, wraps cleanly inside its cell)
                Item {
                    objectName: "cell-message"
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.left: parent.left
                    anchors.leftMargin: page.fromTheRight ? 0 : page.dateColWidth + page.levelColWidth
                    anchors.right: parent.right
                    anchors.rightMargin: page.fromTheRight ? page.dateColWidth + page.levelColWidth : 0
                    clip: true

                    QQC2.Label {
                        id: messageLabel
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.top: parent.top
                        anchors.leftMargin: page.fromTheRight ? Kirigami.Units.largeSpacing : Kirigami.Units.mediumSpacing
                        anchors.rightMargin: page.fromTheRight ? Kirigami.Units.mediumSpacing : Kirigami.Units.largeSpacing
                        anchors.topMargin: 5
                        font.family: "monospace"
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        color: logRow.modelData.level === "error"
                            ? Kirigami.Theme.negativeTextColor
                            : (logRow.modelData.level === "warning"
                                ? Kirigami.Theme.neutralTextColor
                                : Kirigami.Theme.textColor)
                        wrapMode: Text.WrapAnywhere
                        text: logRow.modelData.payload
                    }
                }
            }
        }
    }
}
