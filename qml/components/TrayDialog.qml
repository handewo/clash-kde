// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Dialogs
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * System tray behavior, menu layout, and custom icon file picker (PNG/ICO).
 */
Kirigami.Dialog {
    id: dialog

    readonly property var clickModes: ["main_window", "system_proxy", "tun_mode", "tray_menu"]
    readonly property var groupModes: ["default", "inline", "disable"]

    property string pendingIconKind: "common"

    title: I18n.t("kde.settings.trayConfig")
    preferredWidth: 500
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel

    function loadAndOpen() {
        const cfg = VergeStore.config || {};
        clickCombo.currentIndex = Math.max(0, clickModes.indexOf(cfg.tray_event || "main_window"));
        groupsCombo.currentIndex = Math.max(0, groupModes.indexOf(cfg.tray_proxy_groups_display_mode || "default"));
        inlineModesCheck.checked = Boolean(cfg.tray_inline_outbound_modes);
        traySpeedCheck.checked = Boolean(cfg.enable_tray_speed);
        commonCustomCheck.checked = Boolean(cfg.common_tray_icon);
        sysproxyCustomCheck.checked = Boolean(cfg.sysproxy_tray_icon);
        tunCustomCheck.checked = Boolean(cfg.tun_tray_icon);
        open();
    }

    function _toLocalPath(fileUrl: url): string {
        let s = String(fileUrl || "");
        if (s.indexOf("file://") === 0)
            s = decodeURIComponent(s.slice(7));
        return s;
    }

    FileDialog {
        id: iconFileDialog
        title: I18n.t("kde.tray.chooseIconFile")
        nameFilters: [I18n.t("kde.tray.iconFilter")]
        onAccepted: {
            const path = dialog._toLocalPath(selectedFile);
            Api.copyIconFile(path, { "icon_type": dialog.pendingIconKind }).then(function () {
                const patch = {};
                patch[dialog.pendingIconKind + "_tray_icon"] = true;
                return VergeStore.patch(patch);
            }).then(function () {
                Notice.success(I18n.t("kde.settings.trayConfig"), path);
            }, function (err) {
                Notice.error(I18n.t("kde.settings.trayConfig"), (err && err.detail) ? String(err.detail) : "");
            });
        }
    }

    onAccepted: {
        VergeStore.patch({
            "tray_event": clickModes[clickCombo.currentIndex] || "main_window",
            "tray_proxy_groups_display_mode": groupModes[groupsCombo.currentIndex] || "default",
            "tray_inline_outbound_modes": inlineModesCheck.checked,
            "enable_tray_speed": traySpeedCheck.checked,
            "common_tray_icon": commonCustomCheck.checked,
            "sysproxy_tray_icon": sysproxyCustomCheck.checked,
            "tun_tray_icon": tunCustomCheck.checked
        }).then(function () {
            Notice.success(I18n.t("kde.settings.trayConfig"), "");
        }, function () {});
    }

    Kirigami.FormLayout {
        QQC2.ComboBox {
            id: clickCombo
            Kirigami.FormData.label: I18n.t("kde.tray.clickAction") + I18n.colon
            model: [
                I18n.t("kde.tray.clickShowWindow"),
                I18n.t("kde.tray.clickToggleSystemProxy"),
                I18n.t("kde.tray.clickToggleTun"),
                I18n.t("kde.tray.clickOpenMenu")
            ]
        }

        QQC2.ComboBox {
            id: groupsCombo
            Kirigami.FormData.label: I18n.t("kde.tray.groups") + I18n.colon
            model: [I18n.t("kde.tray.groupsSubmenu"), I18n.t("kde.tray.groupsInline"), I18n.t("kde.tray.groupsHidden")]
        }

        QQC2.CheckBox {
            id: inlineModesCheck
            Kirigami.FormData.label: I18n.t("kde.tray.outboundModes") + I18n.colon
            text: I18n.t("kde.tray.outboundModesInline")
        }

        QQC2.CheckBox {
            id: traySpeedCheck
            Kirigami.FormData.label: I18n.t("kde.tray.speedLabel") + I18n.colon
            text: I18n.t("kde.tray.speedLabelShow")
        }

        RowLayout {
            Kirigami.FormData.label: I18n.t("kde.tray.commonIcon") + I18n.colon
            QQC2.CheckBox { id: commonCustomCheck; text: I18n.t("kde.tray.custom") }
            QQC2.Button {
                text: I18n.t("kde.m4.browse")
                onClicked: { dialog.pendingIconKind = "common"; iconFileDialog.open(); }
            }
        }

        RowLayout {
            Kirigami.FormData.label: I18n.t("kde.tray.sysproxyIcon") + I18n.colon
            QQC2.CheckBox { id: sysproxyCustomCheck; text: I18n.t("kde.tray.custom") }
            QQC2.Button {
                text: I18n.t("kde.m4.browse")
                onClicked: { dialog.pendingIconKind = "sysproxy"; iconFileDialog.open(); }
            }
        }

        RowLayout {
            Kirigami.FormData.label: I18n.t("kde.tray.tunIcon") + I18n.colon
            QQC2.CheckBox { id: tunCustomCheck; text: I18n.t("kde.tray.custom") }
            QQC2.Button {
                text: I18n.t("kde.m4.browse")
                onClicked: { dialog.pendingIconKind = "tun"; iconFileDialog.open(); }
            }
        }
    }
}
