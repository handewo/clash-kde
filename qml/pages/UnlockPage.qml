// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Media & AI Unlock page backed by `clash-verge-media-unlock`.
 */
Kirigami.ScrollablePage {
    id: page

    title: I18n.t("kde.nav.unlock")

    Component.onCompleted: UnlockStore.load()

    actions: [
        Kirigami.Action {
            text: UnlockStore.checkingAll ? I18n.t("kde.unlock.checking") : I18n.t("kde.unlock.checkAll")
            icon.name: "speedometer"
            enabled: RunState.coreRunning && !UnlockStore.checkingAll
            onTriggered: UnlockStore.checkAll()
        }
    ]

    function statusColor(status: string): color {
        const s = (status || "").toLowerCase();
        if (s.indexOf("yes") === 0)
            return Kirigami.Theme.positiveTextColor;
        if (s.indexOf("no") === 0 || s.indexOf("failed") >= 0)
            return Kirigami.Theme.negativeTextColor;
        if (s.indexOf("soon") >= 0 || s.indexOf("originals") >= 0)
            return Kirigami.Theme.neutralTextColor;
        return Kirigami.Theme.disabledTextColor;
    }

    ColumnLayout {
        width: page.width - page.leftPadding - page.rightPadding
        spacing: Kirigami.Units.largeSpacing

        QQC2.Label {
            Layout.fillWidth: true
            color: Kirigami.Theme.disabledTextColor
            wrapMode: Text.WordWrap
            text: I18n.t("kde.unlock.subtitle")
        }

        GridLayout {
            Layout.fillWidth: true
            columns: Math.max(1, Math.min(3, Math.floor(Math.max(320, page.width - Kirigami.Units.largeSpacing * 4) / 260)))
            columnSpacing: Kirigami.Units.mediumSpacing
            rowSpacing: Kirigami.Units.mediumSpacing

            Repeater {
                model: UnlockStore.items

                delegate: Rectangle {
                    id: card
                    required property var modelData
                    readonly property string itemName: String(modelData.name || "")
                    readonly property string itemStatus: String(modelData.status || "Pending")
                    readonly property string itemRegion: modelData.region ? String(modelData.region) : ""
                    readonly property string itemTime: modelData.check_time ? String(modelData.check_time) : ""
                    readonly property bool busy: UnlockStore.isChecking(itemName)

                    Layout.fillWidth: true
                    implicitHeight: cardCol.implicitHeight + Kirigami.Units.largeSpacing * 2
                    radius: Kirigami.Units.cornerRadius
                    color: Kirigami.Theme.alternateBackgroundColor
                    border.width: 1
                    border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.14)

                    ColumnLayout {
                        id: cardCol
                        anchors.fill: parent
                        anchors.margins: Kirigami.Units.largeSpacing
                        spacing: Kirigami.Units.smallSpacing

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Kirigami.Units.smallSpacing

                            QQC2.Label {
                                Layout.fillWidth: true
                                font.bold: true
                                elide: Text.ElideRight
                                text: card.itemName
                            }

                            Rectangle {
                                implicitWidth: stLbl.implicitWidth + 12
                                implicitHeight: stLbl.implicitHeight + 4
                                radius: 4
                                color: {
                                    const c = page.statusColor(card.itemStatus);
                                    return Qt.rgba(c.r, c.g, c.b, 0.16);
                                }

                                QQC2.Label {
                                    id: stLbl
                                    anchors.centerIn: parent
                                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                                    font.bold: true
                                    color: page.statusColor(card.itemStatus)
                                    text: card.busy ? I18n.t("kde.unlock.checking") : I18n.unlockStatus(card.itemStatus)
                                }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true

                            QQC2.Label {
                                Layout.fillWidth: true
                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                color: Kirigami.Theme.disabledTextColor
                                elide: Text.ElideRight
                                text: card.itemRegion.length > 0
                                    ? I18n.t("kde.unlock.region", { "region": card.itemRegion })
                                    : (card.itemTime.length > 0 ? I18n.t("kde.unlock.updated", { "time": card.itemTime }) : "—")
                            }

                            QQC2.ToolButton {
                                text: I18n.t("kde.unlock.checkOne")
                                icon.name: "speedometer"
                                display: QQC2.AbstractButton.TextBesideIcon
                                enabled: RunState.coreRunning && !card.busy
                                onClicked: UnlockStore.checkOne(card.itemName)
                            }
                        }
                    }
                }
            }
        }
    }
}
