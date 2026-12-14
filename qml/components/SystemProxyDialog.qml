// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * System Proxy options dialog: proxy host, PAC mode & script editor, proxy
 * guard & interval, default/custom bypass list, and live observed KDE status.
 */
Kirigami.Dialog {
    id: dialog

    title: I18n.t("kde.settings.sysProxyConfig")
    preferredWidth: 560
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel

    function loadAndOpen() {
        const cfg = VergeStore.config || {};
        hostField.text = cfg.proxy_host ? String(cfg.proxy_host) : "127.0.0.1";
        guardCheck.checked = Boolean(cfg.enable_proxy_guard);
        guardDurationSpin.value = Number(cfg.proxy_guard_duration || 30);
        pacCheck.checked = Boolean(cfg.proxy_auto_config);
        defaultBypassCheck.checked = cfg.use_default_bypass !== undefined ? Boolean(cfg.use_default_bypass) : true;
        bypassField.text = cfg.system_proxy_bypass ? String(cfg.system_proxy_bypass) : "";
        pacContentArea.text = cfg.pac_file_content ? String(cfg.pac_file_content) : "";
        VergeStore.refresh();
        open();
    }

    onAccepted: {
        const patch = {
            "proxy_host": hostField.text.trim() || "127.0.0.1",
            "enable_proxy_guard": guardCheck.checked,
            "proxy_guard_duration": guardDurationSpin.value,
            "proxy_auto_config": pacCheck.checked,
            "use_default_bypass": defaultBypassCheck.checked,
            "system_proxy_bypass": bypassField.text.trim()
        };
        if (pacContentArea.text.trim().length > 0)
            patch.pac_file_content = pacContentArea.text;
        VergeStore.patch(patch).then(function () {
            Notice.success(I18n.t("kde.settings.sysProxyConfig"), "");
        }, function () {});
    }

    ColumnLayout {
        spacing: Kirigami.Units.mediumSpacing

        Kirigami.FormLayout {
            Layout.fillWidth: true

            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.sysproxy.statusLabel") + I18n.colon
                text: VergeStore.observedSystemProxyEnabled
                    ? (I18n.t("kde.sysproxy.statusOn") + " (" + (VergeStore.systemProxy.server || "") + ")")
                    : I18n.t("kde.sysproxy.statusOff")
            }

            QQC2.TextField {
                id: hostField
                Kirigami.FormData.label: I18n.t("kde.sysproxy.host") + I18n.colon
                Layout.fillWidth: true
            }

            QQC2.CheckBox {
                id: guardCheck
                Kirigami.FormData.label: I18n.t("kde.sysproxy.guard") + I18n.colon
                text: I18n.t("kde.sysproxy.guardDesc")
            }

            QQC2.SpinBox {
                id: guardDurationSpin
                visible: guardCheck.checked
                Kirigami.FormData.label: I18n.t("kde.sysproxy.guardInterval") + I18n.colon
                from: 5
                to: 600
                editable: true
            }

            QQC2.CheckBox {
                id: defaultBypassCheck
                Kirigami.FormData.label: I18n.t("kde.sysproxy.bypass") + I18n.colon
                text: I18n.t("kde.sysproxy.bypassDefault")
            }

            QQC2.TextField {
                id: bypassField
                Kirigami.FormData.label: I18n.t("kde.sysproxy.bypassCustom") + I18n.colon
                Layout.fillWidth: true
                placeholderText: "localhost,127.0.0.1,192.168.0.0/16"
            }

            QQC2.CheckBox {
                id: pacCheck
                Kirigami.FormData.label: I18n.t("kde.sysproxy.pac") + I18n.colon
                text: I18n.t("kde.sysproxy.pacDesc")
            }
        }

        QQC2.ScrollView {
            visible: pacCheck.checked
            Layout.fillWidth: true
            Layout.preferredHeight: 160

            QQC2.TextArea {
                id: pacContentArea
                font.family: "monospace"
                wrapMode: TextEdit.NoWrap
            }
        }
    }
}
