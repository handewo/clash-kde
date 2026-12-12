// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami
import org.kde.quickcharts as Charts

import io.github.handewo.clash_kde

/**
 * Sidebar footer showing live upload/download speeds, memory usage, and a
 * mini sparkline. Clicking opens a detailed traffic popover with 1/5/10 min
 * history, session totals, and active connection count.
 */
Item {
    id: footer

    property bool collapsed: false

    implicitHeight: collapsed ? collapsedButton.implicitHeight : expandedCard.implicitHeight
    implicitWidth: collapsed ? collapsedButton.implicitWidth : expandedCard.implicitWidth

    QQC2.ToolButton {
        id: collapsedButton
        visible: footer.collapsed
        anchors.horizontalCenter: parent.horizontalCenter
        icon.name: "network-receive-symbolic"
        QQC2.ToolTip.visible: hovered
        QQC2.ToolTip.text: "↑ " + Traffic.formatRate(Traffic.up)
            + " · ↓ " + Traffic.formatRate(Traffic.down)
            + " · " + Traffic.formatBytes(Traffic.memory)
        onClicked: trafficPopover.open()
    }

    QQC2.ItemDelegate {
        id: expandedCard
        visible: !footer.collapsed
        anchors.left: parent.left
        anchors.right: parent.right
        leftPadding: Kirigami.Units.smallSpacing
        rightPadding: Kirigami.Units.smallSpacing
        topPadding: Kirigami.Units.smallSpacing
        bottomPadding: Kirigami.Units.mediumSpacing
        hoverEnabled: true
        onClicked: trafficPopover.open()

        contentItem: ColumnLayout {
            spacing: Kirigami.Units.smallSpacing

            Kirigami.Separator {
                Layout.fillWidth: true
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing

                Rectangle {
                    Layout.preferredWidth: 8
                    Layout.preferredHeight: 8
                    radius: 4
                    color: RunState.coreRunning ? Kirigami.Theme.positiveTextColor : Kirigami.Theme.disabledTextColor
                }

                QQC2.Label {
                    Layout.fillWidth: true
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    color: Kirigami.Theme.disabledTextColor
                    elide: Text.ElideRight
                    text: RunState.coreRunning
                        ? (RunState.mode + " · " + Traffic.formatBytes(Traffic.memory))
                        : I18n.t("kde.traffic.coreStopped")
                }

                QQC2.Label {
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    color: Kirigami.Theme.disabledTextColor
                    text: RunState.coreRunning ? String(Traffic.activeConnections) : ""
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    Layout.fillWidth: true
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    color: Kirigami.Theme.positiveTextColor
                    text: "↑ " + Traffic.formatRate(Traffic.up)
                    elide: Text.ElideRight
                }

                QQC2.Label {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignRight
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    color: Kirigami.Theme.highlightColor
                    text: "↓ " + Traffic.formatRate(Traffic.down)
                    elide: Text.ElideRight
                }
            }

            Charts.LineChart {
                Layout.fillWidth: true
                Layout.preferredHeight: 34
                interpolate: true
                lineWidth: 1.5
                fillOpacity: 0.16
                yRange {
                    automatic: true
                    from: 0
                    minimum: 1024
                }
                colorSource: Charts.ArraySource {
                    array: [Kirigami.Theme.highlightColor, Kirigami.Theme.positiveTextColor]
                }
                valueSources: [
                    Charts.ArraySource {
                        array: Traffic.sparklineDown
                    },
                    Charts.ArraySource {
                        array: Traffic.sparklineUp
                    }
                ]
            }
        }
    }

    QQC2.Popup {
        id: trafficPopover
        parent: QQC2.Overlay.overlay
        x: Math.max(Kirigami.Units.largeSpacing, footer.mapToItem(QQC2.Overlay.overlay, footer.width + Kirigami.Units.smallSpacing, 0).x)
        y: Math.max(
            Kirigami.Units.largeSpacing,
            Math.min(
                (QQC2.Overlay.overlay ? QQC2.Overlay.overlay.height : 600) - height - Kirigami.Units.largeSpacing,
                footer.mapToItem(QQC2.Overlay.overlay, 0, footer.height - height).y
            )
        )
        width: 360
        padding: Kirigami.Units.largeSpacing
        modal: false
        focus: true
        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside

        contentItem: ColumnLayout {
            spacing: Kirigami.Units.mediumSpacing

            RowLayout {
                Layout.fillWidth: true

                Kirigami.Heading {
                    Layout.fillWidth: true
                    level: 4
                    text: I18n.t("kde.traffic.title")
                }

                RowLayout {
                    spacing: 2
                    Repeater {
                        model: [1, 5, 10]
                        delegate: QQC2.ToolButton {
                            required property int modelData
                            text: modelData + "m"
                            checkable: true
                            checked: Traffic.windowMinutes === modelData
                            onClicked: Traffic.windowMinutes = modelData
                        }
                    }
                }
            }

            Charts.LineChart {
                Layout.fillWidth: true
                Layout.preferredHeight: 110
                interpolate: true
                lineWidth: 2
                fillOpacity: 0.18
                yRange {
                    automatic: true
                    from: 0
                    minimum: 1024
                }
                colorSource: Charts.ArraySource {
                    array: [Kirigami.Theme.highlightColor, Kirigami.Theme.positiveTextColor]
                }
                valueSources: [
                    Charts.ArraySource {
                        array: Traffic.windowDown
                    },
                    Charts.ArraySource {
                        array: Traffic.windowUp
                    }
                ]
            }

            GridLayout {
                Layout.fillWidth: true
                columns: 2
                columnSpacing: Kirigami.Units.largeSpacing
                rowSpacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    text: I18n.t("kde.traffic.uploadRate")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.alignment: Qt.AlignRight
                    color: Kirigami.Theme.positiveTextColor
                    text: Traffic.formatRate(Traffic.up)
                }

                QQC2.Label {
                    text: I18n.t("kde.traffic.downloadRate")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.alignment: Qt.AlignRight
                    color: Kirigami.Theme.highlightColor
                    text: Traffic.formatRate(Traffic.down)
                }

                QQC2.Label {
                    text: I18n.t("kde.traffic.totalUploaded")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.alignment: Qt.AlignRight
                    text: Traffic.formatBytes(Traffic.upTotal)
                }

                QQC2.Label {
                    text: I18n.t("kde.traffic.totalDownloaded")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.alignment: Qt.AlignRight
                    text: Traffic.formatBytes(Traffic.downTotal)
                }

                QQC2.Label {
                    text: I18n.t("kde.traffic.activeConnections")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.alignment: Qt.AlignRight
                    text: String(Traffic.activeConnections)
                }

                QQC2.Label {
                    text: I18n.t("kde.traffic.coreMemory")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.alignment: Qt.AlignRight
                    text: Traffic.formatBytes(Traffic.memory)
                }
            }
        }
    }
}
