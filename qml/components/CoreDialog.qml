// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Core selection (Release vs Alpha), managed core upgrade, and GeoData update.
 */
Kirigami.Dialog {
    id: dialog

    property bool busy: false
    property string statusMsg: ""
    property bool statusError: false

    title: I18n.t("kde.settings.coreConfig")
    preferredWidth: 480
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Close

    function loadAndOpen() {
        statusMsg = "";
        statusError = false;
        open();
    }

    function switchCore(coreName: string) {
        if (busy || VergeStore.clashCore === coreName)
            return;
        busy = true;
        statusMsg = "";
        Api.changeClashCore(coreName).then(function (failure) {
            busy = false;
            if (failure && failure.detail) {
                statusError = true;
                statusMsg = String(failure.detail);
            } else {
                statusError = false;
                statusMsg = I18n.t("kde.core.switchedTo", { "name": coreName });
                VergeStore.refresh();
                ClashStore.refresh();
            }
        }, function (err) {
            busy = false;
            statusError = true;
            statusMsg = (err && err.detail) ? String(err.detail) : "";
        });
    }

    ColumnLayout {
        spacing: Kirigami.Units.mediumSpacing

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: dialog.statusMsg.length > 0
            type: dialog.statusError ? Kirigami.MessageType.Error : Kirigami.MessageType.Positive
            text: dialog.statusMsg
        }

        Kirigami.FormLayout {
            Layout.fillWidth: true

            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.settings.coreVersion") + I18n.colon
                font.bold: true
                text: VergeStore.clashCore + (ClashStore.version ? (" (" + ClashStore.version + ")") : "")
            }

            RowLayout {
                Kirigami.FormData.label: I18n.t("kde.core.channel") + I18n.colon
                spacing: Kirigami.Units.smallSpacing

                QQC2.Button {
                    text: I18n.t("kde.core.release")
                    checked: VergeStore.clashCore === "verge-mihomo"
                    enabled: !dialog.busy
                    onClicked: dialog.switchCore("verge-mihomo")
                }

                QQC2.Button {
                    text: I18n.t("kde.core.alpha")
                    checked: VergeStore.clashCore === "verge-mihomo-alpha"
                    enabled: !dialog.busy
                    onClicked: dialog.switchCore("verge-mihomo-alpha")
                }
            }

            RowLayout {
                Kirigami.FormData.label: I18n.t("kde.core.maintenance") + I18n.colon
                spacing: Kirigami.Units.smallSpacing

                QQC2.Button {
                    text: I18n.t("kde.core.upgrade")
                    icon.name: "system-software-update"
                    enabled: !dialog.busy
                    onClicked: {
                        dialog.busy = true;
                        Api.upgradeClashCore(false).then(function (report) {
                            dialog.busy = false;
                            dialog.statusError = false;
                            dialog.statusMsg = report && report.upgraded ? I18n.t("kde.core.upgraded") : I18n.t("kde.core.upToDate");
                            ClashStore.refresh();
                        }, function (err) {
                            dialog.busy = false;
                            dialog.statusError = true;
                            dialog.statusMsg = (err && err.detail) ? String(err.detail) : "";
                        });
                    }
                }

                QQC2.Button {
                    text: I18n.t("kde.core.updateGeo")
                    icon.name: "globe"
                    enabled: !dialog.busy && RunState.coreRunning
                    onClicked: {
                        dialog.busy = true;
                        Api.mihomoUpdateGeo().then(function () {
                            dialog.busy = false;
                            dialog.statusError = false;
                            dialog.statusMsg = I18n.t("kde.core.geoUpdated");
                        }, function (err) {
                            dialog.busy = false;
                            dialog.statusError = true;
                            dialog.statusMsg = (err && err.detail) ? String(err.detail) : "";
                        });
                    }
                }
            }
        }
    }
}
