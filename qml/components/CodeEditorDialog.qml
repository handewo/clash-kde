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
 * Syntax-highlighted YAML / JavaScript editor & read-only viewer dialog with
 * inline `ValidationOutcome` reporting.
 */
Kirigami.Dialog {
    id: dialog

    property string profileUid: ""
    property string profileName: ""
    property string syntaxDefinition: "YAML" // "YAML" | "JavaScript"
    property bool readOnly: false
    property bool saving: false
    property string validationSeverity: "" // "" | "positive" | "warning" | "error"
    property string validationMessage: ""

    title: readOnly
        ? I18n.t("kde.profiles.runtimeTitle")
        : I18n.t("kde.profiles.editorTitle", { "name": profileName })
    preferredWidth: Math.min(820, (parent ? parent.width : 900) - 80)
    preferredHeight: Math.min(620, (parent ? parent.height : 700) - 80)
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.NoButton

    function openForProfile(uid: string, name: string, definition: string) {
        profileUid = uid;
        profileName = name || uid;
        syntaxDefinition = definition || "YAML";
        readOnly = false;
        validationSeverity = "";
        validationMessage = "";
        editor.text = "";
        open();
        Api.readProfileFile(uid).then(function (content) {
            editor.text = typeof content === "string" ? content : "";
        }, function (err) {
            validationSeverity = "error";
            validationMessage = (err && err.detail) ? String(err.detail) : I18n.t("profiles.page.feedback.errors.readFailed");
        });
    }

    function openRuntimeViewer() {
        profileUid = "";
        profileName = "";
        syntaxDefinition = "YAML";
        readOnly = true;
        validationSeverity = "";
        validationMessage = "";
        editor.text = "";
        open();
        Api.getRuntimeYaml().then(function (content) {
            editor.text = typeof content === "string" ? content : "";
        }, function (err) {
            validationSeverity = "error";
            validationMessage = (err && err.detail) ? String(err.detail) : "";
        });
    }

    function save() {
        if (readOnly || saving || !profileUid)
            return;
        saving = true;
        validationSeverity = "";
        validationMessage = "";
        Api.saveProfileFile(profileUid, editor.text).then(function (outcome) {
            saving = false;
            if (!outcome || outcome.status === "valid") {
                Notice.success(I18n.t("kde.profiles.validationValid"), profileName);
                ProfilesStore.refresh();
                dialog.close();
            } else if (outcome.status === "invalid") {
                validationSeverity = "error";
                validationMessage = I18n.t("kde.profiles.validationInvalid", {
                    "kind": outcome.kind || "invalid",
                    "message": outcome.message || ""
                });
            } else if (outcome.status === "busy") {
                validationSeverity = "warning";
                validationMessage = I18n.t("kde.profiles.validationBusy");
            } else {
                validationSeverity = "warning";
                validationMessage = I18n.t("kde.profiles.validationSkipped", {
                    "reason": outcome.reason || ""
                });
            }
        }, function (err) {
            saving = false;
            validationSeverity = "error";
            validationMessage = (err && err.detail) ? String(err.detail) : "";
        });
    }

    customFooterActions: [
        Kirigami.Action {
            text: I18n.t("kde.profiles.save")
            icon.name: "document-save"
            visible: !dialog.readOnly
            enabled: !dialog.saving
            onTriggered: dialog.save()
        },
        Kirigami.Action {
            text: dialog.readOnly ? I18n.t("kde.profiles.close") : I18n.t("kde.profiles.cancel")
            icon.name: "dialog-close"
            onTriggered: dialog.close()
        }
    ]

    ColumnLayout {
        spacing: Kirigami.Units.smallSpacing

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: dialog.validationMessage.length > 0
            type: dialog.validationSeverity === "error"
                ? Kirigami.MessageType.Error
                : (dialog.validationSeverity === "warning"
                    ? Kirigami.MessageType.Warning
                    : Kirigami.MessageType.Positive)
            text: dialog.validationMessage
        }

        QQC2.ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: 460
            clip: true

            QQC2.TextArea {
                id: editor
                readOnly: dialog.readOnly
                wrapMode: TextEdit.NoWrap
                font.family: "monospace"
                selectByMouse: true
                tabStopDistance: 16

                SyntaxHighlighting.SyntaxHighlighter {
                    textEdit: editor
                    definition: dialog.syntaxDefinition
                }
            }
        }
    }
}
