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
        title: "Choose Tray Icon"
        nameFilters: ["Images (*.png *.ico)"]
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
            Kirigami.FormData.label: "Left-click Action:"
            model: ["Show Window", "Toggle System Proxy", "Toggle TUN Mode", "Open Tray Menu"]
        }

        QQC2.ComboBox {
            id: groupsCombo
            Kirigami.FormData.label: "Proxy Groups:"
            model: ["Submenu", "Inline", "Hidden"]
        }

        QQC2.CheckBox {
            id: inlineModesCheck
            Kirigami.FormData.label: "Outbound Modes:"
            text: "Show Rule / Global / Direct inline"
        }

        QQC2.CheckBox {
            id: traySpeedCheck
            Kirigami.FormData.label: "Speed Label:"
            text: "Show live upload/download speed in tray"
        }

        RowLayout {
            Kirigami.FormData.label: "Common Icon:"
            QQC2.CheckBox { id: commonCustomCheck; text: "Custom" }
            QQC2.Button {
                text: I18n.t("kde.m4.browse")
                onClicked: { dialog.pendingIconKind = "common"; iconFileDialog.open(); }
            }
        }

        RowLayout {
            Kirigami.FormData.label: "System Proxy Icon:"
            QQC2.CheckBox { id: sysproxyCustomCheck; text: "Custom" }
            QQC2.Button {
                text: I18n.t("kde.m4.browse")
                onClicked: { dialog.pendingIconKind = "sysproxy"; iconFileDialog.open(); }
            }
        }

        RowLayout {
            Kirigami.FormData.label: "TUN Icon:"
            QQC2.CheckBox { id: tunCustomCheck; text: "Custom" }
            QQC2.Button {
                text: I18n.t("kde.m4.browse")
                onClicked: { dialog.pendingIconKind = "tun"; iconFileDialog.open(); }
            }
        }
    }
}
