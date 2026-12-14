// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Privileged service (`clash-verge-service`) lifecycle dialog: install,
 * reinstall, force repair, uninstall, or continue with sidecar.
 */
Kirigami.Dialog {
    id: dialog

    property string triggerReason: ""
    property bool busy: false
    property string errorText: ""

    title: I18n.t("kde.settings.serviceMode")
    preferredWidth: 500
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Close

    function openWithReason(reason: string) {
        triggerReason = reason || "";
        errorText = "";
        RunState.refresh();
        open();
    }

    function _run(promise: var, okTitle: string) {
        busy = true;
        errorText = "";
        promise.then(function () {
            busy = false;
            RunState.refresh();
            Notice.success(okTitle, "");
        }, function (err) {
            busy = false;
            errorText = (err && err.detail) ? String(err.detail) : String(err || "");
            RunState.refresh();
        });
    }

    ColumnLayout {
        spacing: Kirigami.Units.mediumSpacing

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: dialog.errorText.length > 0
            type: Kirigami.MessageType.Error
            text: dialog.errorText
        }

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: RunState.serviceUnavailableReason.length > 0
            type: Kirigami.MessageType.Warning
            text: RunState.serviceUnavailableReason
        }

        Kirigami.FormLayout {
            Layout.fillWidth: true

            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.settings.privilegedService") + I18n.colon
                font.bold: true
                text: I18n.serviceState(RunState.service)
            }

            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.settings.runningMode") + I18n.colon
                text: I18n.runMode(RunState.mode)
            }

            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.toolbar.tun") + I18n.colon
                text: RunState.tunCapable ? I18n.t("kde.service.tunReady") : I18n.t("kde.service.tunNeedsService")
            }
        }

        Flow {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing

            QQC2.Button {
                text: I18n.t("kde.m4.serviceInstall")
                icon.name: "install"
                enabled: !dialog.busy && RunState.service === "notInstalled"
                onClicked: dialog._run(Api.installService(), text)
            }

            QQC2.Button {
                text: I18n.t("kde.m4.serviceReinstall")
                icon.name: "view-refresh"
                enabled: !dialog.busy && RunState.service !== "notInstalled"
                onClicked: dialog._run(Api.reinstallService(), text)
            }

            QQC2.Button {
                text: I18n.t("kde.m4.serviceRepair")
                icon.name: "tools-wizard"
                enabled: !dialog.busy
                onClicked: dialog._run(Api.repairService(), text)
            }

            QQC2.Button {
                text: I18n.t("kde.m4.serviceUninstall")
                icon.name: "edit-delete"
                enabled: !dialog.busy && RunState.service !== "notInstalled"
                onClicked: dialog._run(Api.uninstallService(), text)
            }

            QQC2.Button {
                text: I18n.t("kde.m4.serviceSidecar")
                icon.name: "go-next"
                enabled: !dialog.busy && RunState.serviceNeedsAttention
                onClicked: dialog._run(Api.continueWithSidecar(), text)
            }
        }
    }
}
