// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Logs page: live `/logs` stream + `get_clash_logs` backfill, level filter,
 * search, pause/resume, order toggle, clear, and open logs directory.
 */
Kirigami.Page {
    id: page

    title: I18n.t("kde.nav.logs")
    padding: 0

    property string levelFilter: "all" // "all" | "debug" | "info" | "warning" | "error"
    property string searchText: ""
    property bool newestFirst: true

    Component.onCompleted: {
        Logs.start(levelFilter === "all" ? "debug" : levelFilter);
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
            return Kirigami.Theme.highlightColor;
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

    header: QQC2.ToolBar {
        contentItem: RowLayout {
            spacing: Kirigami.Units.smallSpacing

            Kirigami.SearchField {
                Layout.fillWidth: true
                Layout.maximumWidth: 360
                placeholderText: I18n.t("kde.logs.searchPlaceholder")
                text: page.searchText
                onTextChanged: page.searchText = text
            }

            Item {
                Layout.fillWidth: true
            }

            RowLayout {
                spacing: 2
                Repeater {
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

    QQC2.ScrollView {
        anchors.fill: parent

        ListView {
            id: logList
            clip: true
            model: page.filteredLogs

            Kirigami.PlaceholderMessage {
                anchors.centerIn: parent
                width: parent.width - (Kirigami.Units.largeSpacing * 4)
                visible: logList.count === 0
                icon.name: "text-x-log"
                text: I18n.t("kde.logs.noLogs")
                explanation: I18n.t("kde.logs.noLogsHint")
            }

            delegate: Rectangle {
                id: logRow
                required property var modelData
                required property int index

                width: logList.width
                implicitHeight: rowLayout.implicitHeight + 10
                color: (index % 2 === 1)
                    ? Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.03)
                    : "transparent"

                RowLayout {
                    id: rowLayout
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: Kirigami.Units.largeSpacing
                    anchors.rightMargin: Kirigami.Units.largeSpacing
                    spacing: Kirigami.Units.smallSpacing

                    QQC2.Label {
                        Layout.preferredWidth: 72
                        font.family: "monospace"
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        color: Kirigami.Theme.disabledTextColor
                        text: logRow.modelData.time
                    }

                    Rectangle {
                        Layout.preferredWidth: 64
                        Layout.preferredHeight: 20
                        radius: 4
                        color: {
                            const c = page.levelColor(logRow.modelData.level);
                            return Qt.rgba(c.r, c.g, c.b, 0.16);
                        }

                        QQC2.Label {
                            anchors.centerIn: parent
                            font.pointSize: Kirigami.Theme.smallFont.pointSize - 1
                            font.bold: true
                            color: page.levelColor(logRow.modelData.level)
                            text: logRow.modelData.level.toUpperCase()
                        }
                    }

                    QQC2.Label {
                        Layout.fillWidth: true
                        font.family: "monospace"
                        font.pointSize: Kirigami.Theme.smallFont.pointSize
                        wrapMode: Text.WrapAnywhere
                        text: logRow.modelData.payload
                    }
                }
            }
        }
    }
}
