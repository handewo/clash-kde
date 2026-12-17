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
 * inline `ValidationOutcome` reporting. It edits a profile's own file, one of
 * the files a profile keeps next to it (rules, proxies, groups, config or
 * script extension), or a global extension; `hint` explains above the editor
 * what the file does.
 */
Kirigami.Dialog {
    id: dialog

    property string profileUid: ""
    property string profileName: ""
    property string syntaxDefinition: "YAML" // "YAML" | "JavaScript"
    property bool readOnly: false
    /** The title to show instead of the usual one; "" for the usual one. */
    property string titleText: ""
    /** What the file being edited does; shown above the editor. Text with simple markup (`<b>`, `<br>`). */
    property string hint: ""
    property bool saving: false
    property string validationSeverity: "" // "" | "positive" | "warning" | "error"
    property string validationMessage: ""

    title: titleText.length > 0 ? titleText : (readOnly
        ? I18n.t("kde.profiles.runtimeTitle")
        : I18n.t("kde.profiles.editorTitle", { "name": profileName }))
    preferredWidth: Math.min(820, (parent ? parent.width : 900) - 80)
    preferredHeight: Math.min(620, (parent ? parent.height : 700) - 80)
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.NoButton

    function openForProfile(uid: string, name: string, definition: string) {
        openFile(uid, "", definition || "YAML", "");
        profileName = name || uid;
        titleText = "";
    }

    /** Opens the file `uid` under a title of its own, explaining what it does. */
    function openFile(uid: string, title: string, definition: string, explanation: string) {
        profileUid = uid;
        profileName = title || uid;
        titleText = title;
        syntaxDefinition = definition || "YAML";
        hint = explanation;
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

    /**
     * Opens a config or script extension: `stage` is one of "globalMerge",
     * "globalScript", "profileMerge" or "profileScript". Above the editor
     * stands what the extension does and where it comes in the order of
     * things, its own step in bold.
     */
    function openExtension(uid: string, title: string, stage: string) {
        openFile(uid, title, stage.endsWith("Script") ? "JavaScript" : "YAML", enhanceHint(stage));
    }

    /** What an extension does and where it comes in the order, as the reference app explains it. */
    function enhanceHint(stage: string): string {
        const steps = {
            "globalMerge": "profiles.modals.editor.enhance.globalMerge",
            "globalScript": "profiles.modals.editor.enhance.globalScript",
            "profileMerge": "profiles.modals.editor.enhance.profileMerge",
            "profileScript": "profiles.modals.editor.enhance.profileScript"
        };
        const order = I18n.t("profiles.modals.editor.enhance.order");
        // The text names each step in a pair of tags named after it. The step
        // at hand is set in bold, the other tags are dropped.
        const mine = new RegExp("<" + stage + ">([\\s\\S]*?)</" + stage + ">");
        const inOrder = order.replace(mine, "<b>$1</b>").replace(/<\/?[A-Za-z]+>/g, "");
        return I18n.t(steps[stage]) + "<br>" + inOrder + "<br>" + I18n.t("profiles.modals.editor.enhance.settingsPriority");
    }

    function openRuntimeViewer() {
        profileUid = "";
        profileName = "";
        titleText = "";
        hint = "";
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
            validationMessage = dialog.describeFailure(err);
        });
    }

    /** Why the backend refused a save: in the user's language where the app names the reason, as it says otherwise. */
    function describeFailure(err: var): string {
        if (err && err.code === "PROFILE_FILE_INVALID")
            return I18n.t("kde.profiles.fileInvalid", { "reason": String(err.detail || "") });
        return (err && err.detail) ? String(err.detail) : "";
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

    // Kirigami lays the content of a dialog out at its implicit height, which would
    // leave the editor as tall as its text. Take the whole of the area the dialog
    // gives its content, so that the editor fills it; what does not fit makes the
    // dialog scroll. Giving the editor a preferred height of its own instead went
    // round with the dialog's own height (a binding loop each time it opened).
    ColumnLayout {
        spacing: Kirigami.Units.smallSpacing
        height: Math.max(implicitHeight, dialog.contentItem.height)

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: dialog.hint.length > 0
            type: Kirigami.MessageType.Information
            text: dialog.hint
        }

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
