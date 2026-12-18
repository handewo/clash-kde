// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami
import org.kde.kirigami.dialogs as KDialogs
import org.kde.syntaxhighlighting as SyntaxHighlighting

import io.github.handewo.clash_kde

/**
 * Syntax-highlighted YAML / JavaScript editor & read-only viewer dialog with
 * inline `ValidationOutcome` reporting. It edits a profile's own file, one of
 * the files a profile keeps next to it (rules, proxies, groups, config or
 * script extension), or a global extension; `hint` explains above the editor
 * what the file does. The file can also be handed to the program the system
 * opens such files with; what is saved there is shown here on return. The
 * dialog has a size of its own or takes the whole window, as chosen in its
 * header and remembered from one opening to the next.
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
    /** The file's text as last read from disk or saved to it. */
    property string loadedText: ""
    /** Set once the file was handed to another program, until the dialog opens a file again. */
    property bool openedElsewhere: false
    /** Whether the editor holds something the file does not: typed here and not saved. */
    readonly property bool edited: editor.text !== loadedText

    title: titleText.length > 0 ? titleText : (readOnly
        ? I18n.t("kde.profiles.runtimeTitle")
        : I18n.t("kde.profiles.editorTitle", { "name": profileName }))
    /** Whether the dialog takes the whole window instead of having a size of its own. */
    property bool expanded: EditorView.expanded

    // Expanded, it leaves a margin the width of Kirigami's largest one; otherwise
    // it keeps a size of its own that fits a small window.
    preferredWidth: expanded
        ? ((parent ? parent.width : 900) - Kirigami.Units.largeSpacing * 2)
        : Math.min(820, (parent ? parent.width : 900) - 80)
    preferredHeight: expanded
        ? ((parent ? parent.height : 700) - Kirigami.Units.largeSpacing * 2)
        : Math.min(620, (parent ? parent.height : 700) - 80)
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.NoButton

    /** Takes the whole window, or gives the dialog its own size back; the choice is kept. */
    function setExpanded(value: bool) {
        expanded = value;
        EditorView.setExpanded(value);
    }

    // Kirigami's header is the title and the close button; this is the same with
    // the button that maximizes the dialog in between.
    header: KDialogs.DialogHeader {
        dialog: dialog

        contentItem: RowLayout {
            spacing: Kirigami.Units.smallSpacing

            Kirigami.Heading {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                text: dialog.title.length === 0 ? " " : dialog.title
                textFormat: Text.PlainText
                elide: Text.ElideRight
                QQC2.ToolTip.visible: truncated && titleHover.hovered
                QQC2.ToolTip.text: dialog.title
                HoverHandler {
                    id: titleHover
                }
            }

            QQC2.ToolButton {
                id: expandButton
                objectName: "expandButton"
                icon.name: dialog.expanded ? "window-restore" : "window-maximize"
                text: dialog.expanded ? I18n.t("kde.profiles.restore") : I18n.t("kde.profiles.maximize")
                display: QQC2.AbstractButton.IconOnly
                QQC2.ToolTip.visible: hovered
                QQC2.ToolTip.text: text
                QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                onClicked: dialog.setExpanded(!dialog.expanded)
            }

            QQC2.ToolButton {
                Layout.alignment: Qt.AlignRight | Qt.AlignTop
                icon.name: hovered ? "window-close" : "window-close-symbolic"
                text: I18n.t("kde.profiles.close")
                display: QQC2.AbstractButton.IconOnly
                onClicked: dialog.reject()
            }
        }
    }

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
        // The last file's text must not pass for this one's, not even while this one is read.
        editor.text = "";
        loadedText = "";
        openedElsewhere = false;
        open();
        Api.readProfileFile(uid).then(function (content) {
            showText(typeof content === "string" ? content : "");
        }, function (err) {
            validationSeverity = "error";
            validationMessage = (err && err.detail) ? String(err.detail) : I18n.t("profiles.page.feedback.errors.readFailed");
        });
    }

    /**
     * Shows `text` as the file's content, from the first line. Clearing first
     * puts the scroll view back to its top, for a file opened after another.
     */
    function showText(text: string) {
        // Clearing first puts the scroll view back to its top, for a file opened after another.
        editor.text = "";
        loadedText = text;
        editor.text = text;
    }

    /**
     * Hands the file to the program the system opens files of its kind with.
     * What is typed here is not in the file yet, so that is said first instead.
     */
    function openElsewhere() {
        if (readOnly || profileUid.length === 0)
            return;
        if (edited) {
            validationSeverity = "warning";
            validationMessage = I18n.t("kde.profiles.openElsewhereFirst");
            return;
        }
        validationSeverity = "";
        validationMessage = "";
        Api.viewProfile(profileUid).then(function () {
            openedElsewhere = true;
        }, function (err) {
            validationSeverity = "error";
            validationMessage = (err && err.detail) ? String(err.detail) : "";
        });
    }

    /**
     * Shows what another program saved to the file since. Nothing typed here is
     * given up for it: with unsaved changes the editor keeps them.
     */
    function showWhatWasSavedElsewhere(): var {
        if (!openedElsewhere || !visible || edited)
            return Promise.resolve(false);
        return Api.readProfileFile(profileUid).then(function (content) {
            const text = typeof content === "string" ? content : "";
            if (text === loadedText || edited)
                return false;
            loadedText = text;
            editor.text = text;
            Notice.info(I18n.t("kde.profiles.reloadedFromFile"), profileName);
            return true;
        }, function () {
            return false;
        });
    }

    /**
     * Moves the cursor one page down or up, the page being what the scroll view
     * shows less the line the cursor is on. Shift keeps the selection's anchor.
     */
    function movePage(down: bool, extend: bool) {
        const line = editor.cursorRectangle.height;
        const page = Math.max(line, editorScroll.contentItem.height - line);
        const target = editor.positionAt(
            editor.cursorRectangle.x,
            editor.cursorRectangle.y + (down ? page : -page));
        if (extend)
            editor.moveCursorSelection(target, TextEdit.SelectCharacters);
        else
            editor.cursorPosition = target;
    }

    // ---- Hooks of the headless self-test (`--smoke`) ----

    /** Opens the file `uid` with `text` in the editor, as if the file held that text. */
    function smokeOpenWith(uid: string, text: string) {
        profileUid = uid;
        profileName = "Smoke";
        titleText = "";
        hint = "";
        syntaxDefinition = "YAML";
        readOnly = false;
        validationSeverity = "";
        validationMessage = "";
        open();
        showText(text);
    }

    /** The dialog's size as it stands, and the editor's with it. */
    function smokeSize(): var {
        return {
            "width": width,
            "height": height,
            "expanded": expanded,
            "editorWidth": editorScroll.width,
            "editorHeight": editorScroll.height
        };
    }

    /** The header's button that maximizes the dialog and gives it its size back. */
    function smokeExpandButton(): var {
        return expandButton;
    }

    /** How the editor sits: whether the dialog's own scroll view and the editor's could scroll, and where the editor is. */
    function smokeScrollState(): var {
        const outer = contentItem.contentItem;
        const inner = editorScroll.contentItem;
        const cursor = editor.cursorRectangle;
        return {
            "dialogScrolls": outer.contentHeight > outer.height + 0.5,
            "editorScrolls": inner.contentHeight > inner.height + 0.5,
            "y": inner.contentY,
            "view": inner.height,
            "cursor": editor.cursorPosition,
            "cursorTop": cursor.y,
            "cursorBottom": cursor.y + cursor.height
        };
    }

    /**
     * What another program saving to the file comes to. The file on disk is read
     * when the window is active again, as after returning from that program.
     */
    function smokeSavedElsewhere(): var {
        openedElsewhere = true;
        return showWhatWasSavedElsewhere().then(function () {
            return editor.text;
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
        loadedText = "";
        openedElsewhere = false;
        open();
        Api.getRuntimeYaml().then(function (content) {
            showText(typeof content === "string" ? content : "");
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

    // What another program saved to the file shows here once the window is active again.
    readonly property Connections hostWindowWatch: Connections {
        target: dialog.contentItem.Window.window
        function onActiveChanged() {
            dialog.showWhatWasSavedElsewhere();
        }
    }

    customFooterActions: [
        Kirigami.Action {
            text: I18n.t("kde.profiles.openElsewhere")
            icon.name: "document-open"
            visible: !dialog.readOnly
            onTriggered: dialog.openElsewhere()
        },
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
    // dialog scroll.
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

        // For the size of the content the editor counts as this high, whatever its
        // text. Were it as tall as its text, the dialog's own scroll view would be
        // the one that scrolls while the editor's, which has the text, took the
        // wheel and the page keys for nothing. Eight lines or so is the least worth
        // opening; in the smallest window with the longest explanation the dialog
        // scrolls by that much.
        QQC2.ScrollView {
            id: editorScroll

            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.preferredHeight: 120
            clip: true

            QQC2.TextArea {
                id: editor
                readOnly: dialog.readOnly
                wrapMode: TextEdit.NoWrap
                font.family: "monospace"
                selectByMouse: true
                tabStopDistance: 16

                // The text control of Qt Quick has no page keys: they neither move
                // the cursor nor scroll, so the editor does it itself.
                Keys.onPressed: function (event) {
                    if (event.key !== Qt.Key_PageUp && event.key !== Qt.Key_PageDown)
                        return;
                    dialog.movePage(event.key === Qt.Key_PageDown, (event.modifiers & Qt.ShiftModifier) !== 0);
                    event.accepted = true;
                }

                SyntaxHighlighting.SyntaxHighlighter {
                    textEdit: editor
                    definition: dialog.syntaxDefinition
                }
            }
        }
    }
}
