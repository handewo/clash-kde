// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami
import org.kde.syntaxhighlighting as SyntaxHighlighting

import io.github.handewo.clash_kde

/**
 * DNS Overwrite dialog: toggle DNS override on/off and edit `dns_config.yaml`
 * with syntax highlighting and live `validate_dns_config` feedback.
 */
Kirigami.Dialog {
    id: dialog

    property string statusMsg: ""
    property bool statusIsError: false
    property bool busy: false

    title: I18n.t("kde.settings.dnsConfig")
    preferredWidth: 720
    preferredHeight: 560
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.NoButton

    function loadAndOpen() {
        statusMsg = "";
        statusIsError = false;
        enableCheck.checked = Boolean(VergeStore.config && VergeStore.config.enable_dns_settings);
        dnsArea.text = "";
        open();
        Api.getDnsConfigContent().then(function (content) {
            dnsArea.text = typeof content === "string" ? content : "";
        }, function (err) {
            statusIsError = true;
            statusMsg = (err && err.detail) ? String(err.detail) : "";
        });
    }

    function applyChanges() {
        busy = true;
        statusMsg = "";
        // Persist toggle first; if enabled, validate and apply dns_config.yaml.
        VergeStore.patch({ "enable_dns_settings": enableCheck.checked }).then(function () {
            if (!enableCheck.checked)
                return Api.applyDnsConfig(false);
            return Api.validateDnsConfig().then(function (outcome) {
                if (outcome && outcome.status === "invalid") {
                    statusIsError = true;
                    statusMsg = outcome.message || I18n.t("kde.dns.invalid");
                    return Promise.reject({ "detail": statusMsg });
                }
                return Api.applyDnsConfig(true);
            });
        }).then(function () {
            busy = false;
            Notice.success(I18n.t("kde.settings.dnsConfig"), "");
            dialog.close();
        }, function (err) {
            busy = false;
            statusIsError = true;
            if (statusMsg.length === 0)
                statusMsg = (err && err.detail) ? String(err.detail) : "";
        });
    }

    customFooterActions: [
        Kirigami.Action {
            text: I18n.t("kde.m4.apply")
            icon.name: "dialog-ok-apply"
            enabled: !dialog.busy
            onTriggered: dialog.applyChanges()
        },
        Kirigami.Action {
            text: I18n.t("kde.profiles.close")
            icon.name: "dialog-close"
            onTriggered: dialog.close()
        }
    ]

    ColumnLayout {
        spacing: Kirigami.Units.smallSpacing

        QQC2.CheckBox {
            id: enableCheck
            text: I18n.t("kde.settings.dnsConfig")
        }

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: dialog.statusMsg.length > 0
            type: dialog.statusIsError ? Kirigami.MessageType.Error : Kirigami.MessageType.Positive
            text: dialog.statusMsg
        }

        QQC2.ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: 380

            QQC2.TextArea {
                id: dnsArea
                font.family: "monospace"
                wrapMode: TextEdit.NoWrap

                SyntaxHighlighting.SyntaxHighlighter {
                    textEdit: dnsArea
                    definition: "YAML"
                }
            }
        }
    }
}
