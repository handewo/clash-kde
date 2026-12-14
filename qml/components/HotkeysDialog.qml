// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Global Hotkeys dialog backed by KDE Plasma's `org.kde.kglobalaccel` D-Bus
 * daemon (Wayland + X11).
 */
Kirigami.Dialog {
    id: dialog

    readonly property var actionsList: [
        { "id": "open_or_close_dashboard", "label": I18n.t("kde.hotkey.openOrCloseDashboard") },
        { "id": "clash_mode_rule", "label": I18n.t("kde.hotkey.clashModeRule") },
        { "id": "clash_mode_global", "label": I18n.t("kde.hotkey.clashModeGlobal") },
        { "id": "clash_mode_direct", "label": I18n.t("kde.hotkey.clashModeDirect") },
        { "id": "toggle_system_proxy", "label": I18n.t("kde.hotkey.toggleSystemProxy") },
        { "id": "toggle_tun_mode", "label": I18n.t("kde.hotkey.toggleTunMode") },
        { "id": "reactivate_profiles", "label": I18n.t("kde.hotkey.reactivateProfiles") },
        { "id": "quit", "label": I18n.t("kde.hotkey.quit") }
    ]

    property var draftMap: ({})

    title: I18n.t("kde.settings.hotkeysConfig")
    preferredWidth: 540
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel

    function loadAndOpen() {
        const cfg = VergeStore.config || {};
        enableCheck.checked = cfg.enable_global_hotkey !== undefined ? Boolean(cfg.enable_global_hotkey) : true;
        const next = {};
        const raw = cfg.hotkeys;
        if (raw && typeof raw.length === "number") {
            for (let i = 0; i < raw.length; ++i) {
                const entry = String(raw[i] || "");
                const idx = entry.indexOf(",");
                if (idx > 0)
                    next[entry.slice(0, idx).trim()] = entry.slice(idx + 1).trim();
            }
        }
        draftMap = next;
        open();
    }

    function setBinding(actionId: string, shortcut: string) {
        const next = Object.assign({}, draftMap);
        next[actionId] = shortcut;
        draftMap = next;
    }

    onAccepted: {
        const entries = [];
        for (let i = 0; i < actionsList.length; ++i) {
            const id = actionsList[i].id;
            const key = (draftMap[id] || "").trim();
            if (key.length > 0)
                entries.push(id + "," + key);
        }
        VergeStore.patch({
            "enable_global_hotkey": enableCheck.checked,
            "hotkeys": entries
        }).then(function () {
            Notice.success(I18n.t("kde.settings.hotkeysConfig"), "");
        }, function () {});
    }

    ColumnLayout {
        spacing: Kirigami.Units.smallSpacing

        QQC2.CheckBox {
            id: enableCheck
            text: I18n.t("kde.hotkey.enable")
        }

        Kirigami.FormLayout {
            Layout.fillWidth: true

            Repeater {
                model: dialog.actionsList

                delegate: RowLayout {
                    id: hkRow
                    required property var modelData
                    Kirigami.FormData.label: modelData.label + ":"
                    spacing: Kirigami.Units.smallSpacing

                    QQC2.TextField {
                        Layout.fillWidth: true
                        enabled: enableCheck.checked
                        placeholderText: I18n.t("kde.hotkey.placeholder")
                        text: dialog.draftMap[hkRow.modelData.id] || ""
                        onTextEdited: dialog.setBinding(hkRow.modelData.id, text)
                    }

                    QQC2.ToolButton {
                        icon.name: "edit-clear"
                        enabled: enableCheck.checked && Boolean(dialog.draftMap[hkRow.modelData.id])
                        QQC2.ToolTip.visible: hovered
                        QQC2.ToolTip.text: I18n.t("kde.m4.clear")
                        onClicked: dialog.setBinding(hkRow.modelData.id, "")
                    }
                }
            }
        }
    }
}
