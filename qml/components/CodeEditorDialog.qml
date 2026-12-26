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
 * script extension), a global extension, or the DNS overwrite file; `hint`
 * explains above the editor what the file does. The file can also be handed
 * to the program the system opens such files with; what is saved there is
 * shown here on return. The dialog has a size of its own or takes the whole
 * window, as chosen in its header and remembered from one opening to the next.
 */
Kirigami.Dialog {
    id: dialog

    property string profileUid: ""
    property string profileName: ""
    /** Which file is open: "profile", a profile's file or an extension, or "dns", the DNS overwrite file. */
    property string document: "profile"
    /** The DNS overwrite's switch, saved with its file: on, the file takes the place of the profile's DNS section. */
    property bool dnsEnabled: false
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
    /** Where a save ends for the self-test; nothing while none waits. */
    property var _settle: null
    /** Whether a profile is in use, whose overwrite the DNS editor's switch can turn; nothing to switch otherwise. */
    readonly property bool hasProfile: ProfilesStore.current.length > 0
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
        document = "profile";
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
     * Hands the open file to the program the system opens files of its kind
     * with: a profile's file, or the DNS overwrite file. What is typed here is
     * not in the file yet, so that is said first instead. Says whether the
     * file was handed over.
     */
    function openElsewhere(): var {
        if (readOnly || (document === "profile" && profileUid.length === 0))
            return Promise.resolve(false);
        if (edited) {
            validationSeverity = "warning";
            validationMessage = I18n.t("kde.profiles.openElsewhereFirst");
            return Promise.resolve(false);
        }
        validationSeverity = "";
        validationMessage = "";
        return dialog.handOverOrStandIn().then(function () {
            openedElsewhere = true;
            return true;
        }, function (err) {
            validationSeverity = "error";
            validationMessage = dialog.describeFailure(err);
            return false;
        });
    }

    /** The call that hands the open file to the other program, which it starts. */
    function handOver(): var {
        return document === "dns" ? Api.viewDnsConfig() : Api.viewProfile(profileUid);
    }

    /** For the self-test: in its place a stand-in that starts no program on the machine the test runs on. */
    property var _handOver: null

    function handOverOrStandIn(): var {
        return dialog._handOver ? dialog._handOver() : dialog.handOver();
    }

    /** The open file's text as it lies on disk. */
    function readOpenFile(): var {
        return document === "dns" ? Api.getDnsConfigContent() : Api.readProfileFile(profileUid);
    }

    /**
     * Shows what another program saved to the file since. Nothing typed here is
     * given up for it: with unsaved changes the editor keeps them.
     */
    function showWhatWasSavedElsewhere(): var {
        if (!openedElsewhere || !visible || edited)
            return Promise.resolve(false);
        return dialog.readOpenFile().then(function (content) {
            const text = typeof content === "string" ? content : "";
            if (text === loadedText || edited)
                return false;
            loadedText = text;
            editor.text = text;
            Notice.info(I18n.t("kde.profiles.reloadedFromFile"), document === "dns" ? titleText : profileName);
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
        document = "profile";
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

    /** The DNS overwrite file with `text` in the editor and the overwrite on or off, without reading the file. */
    function smokeOpenDnsWith(text: string, on: bool) {
        openDnsDocument();
        dnsEnabled = on;
        showText(text);
    }

    /** What the DNS overwrite editor shows: whether it is open, its switch, the texts on show and what the footer offers. */
    function smokeDnsState(): var {
        return {
            "open": visible,
            "document": document,
            "title": title,
            "switchOnShow": dnsSwitch.visible,
            "enabled": dnsEnabled,
            "text": editor.text,
            "edited": edited,
            "severity": validationSeverity,
            "message": validationMessage,
            "hint": hint,
            // What the footer offers beyond Save and Cancel: the first custom action is "Open in External Editor".
            "openElsewhere": dialog.customFooterActions.length > 0 ? dialog.customFooterActions[0].visible : null,
            "handedOver": openedElsewhere
        };
    }

    /** Puts `text` in the editor, as typing it would. */
    function smokeType(text: string) {
        editor.text = text;
    }

    /**
     * Saves as pressing Save does, and says how that ended once it has:
     * "saved", "refused" (the file is not what the core takes) or "failed".
     */
    function smokeSave(): var {
        return new Promise(function (resolve) {
            dialog._settle = resolve;
            save();
        });
    }

    /** Ends what `smokeSave()` waits for, if anything does. */
    function settle(how: string) {
        const resolve = dialog._settle;
        if (resolve) {
            dialog._settle = null;
            resolve(how);
        }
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

    /** Which file is open, for a stand-in that hands files over. */
    function smokeDocument(): var {
        return { "document": document, "uid": profileUid };
    }

    /** Puts `standIn` in the place of the call that starts the other program, or none back. */
    function smokeUseHandOver(standIn) {
        dialog._handOver = standIn;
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
        document = "profile";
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

    /**
     * Opens the DNS overwrite file, `dns_config.yaml`, with the overwrite's
     * switch above it. Save writes what is typed when the core takes it, and
     * puts the file in force for the profile in use while the overwrite is on
     * for it.
     */
    function openDnsConfig() {
        openDnsDocument();
        Api.getDnsConfigContent().then(function (content) {
            showText(typeof content === "string" ? content : "");
        }, function (err) {
            validationSeverity = "error";
            validationMessage = dialog.describeFailure(err);
        });
    }

    // The DNS overwrite file opened, empty, with its switch as the configuration has it.
    function openDnsDocument() {
        document = "dns";
        profileUid = "";
        profileName = "";
        titleText = I18n.t("kde.settings.dnsConfig");
        hint = I18n.t("kde.settings.dnsWarning");
        syntaxDefinition = "YAML";
        readOnly = false;
        dnsEnabled = dialog.overwriteEnabled();
        validationSeverity = "";
        validationMessage = "";
        editor.text = "";
        loadedText = "";
        openedElsewhere = false;
        open();
    }

    /**
     * Whether the overwrite is on for the profile in use. The state is kept
     * for each profile; before a profile has one of its own, the general
     * setting counts, as in Clash Verge Rev.
     */
    function overwriteEnabled(): bool {
        const config = VergeStore.config;
        const uid = ProfilesStore.current;
        if (!config || uid.length === 0)
            return false;
        const own = config.profile_dns_settings ? config.profile_dns_settings[uid] : null;
        return (own && own.enabled !== undefined) ? Boolean(own.enabled) : Boolean(config.enable_dns_settings);
    }

    function save() {
        if (readOnly || saving)
            return;
        if (document === "dns") {
            saveDnsFile();
            return;
        }
        if (!profileUid)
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
                settle("saved");
            } else {
                showNotValid(outcome);
                settle("refused");
            }
        }, function (err) {
            saving = false;
            validationSeverity = "error";
            validationMessage = dialog.describeFailure(err);
            settle("failed");
        });
    }

    /**
     * Saves the DNS overwrite file as typed, then the overwrite's switch for
     * the profile in use. The core's word on the file comes first: what it
     * refuses stays out of the file and in the editor. While the overwrite is
     * on for the profile, the backend puts the file in force as it saves.
     */
    function saveDnsFile() {
        const wasEnabled = dialog.overwriteEnabled();
        saving = true;
        validationSeverity = "";
        validationMessage = "";
        Api.saveDnsConfigFile(editor.text, wasEnabled).then(function (outcome) {
            if (outcome && outcome.status !== "valid") {
                saving = false;
                showNotValid(outcome);
                settle("refused");
                return null;
            }
            if (dnsEnabled === wasEnabled)
                return null;
            return dialog.setOverwrite(dnsEnabled, null);
        }).then(function () {
            saving = false;
            loadedText = editor.text;
            Notice.success(I18n.t("kde.settings.dnsSaved"), "");
            dialog.close();
            settle("saved");
        }, function (err) {
            saving = false;
            validationSeverity = "error";
            validationMessage = dialog.describeFailure(err);
            settle("failed");
        });
    }

    /**
     * Switches the overwrite for the profile in use, and with it the file.
     * A subscription with DNS settings of its own is not overridden before
     * the question is answered; `confirmation` is the answer, the source the
     * backend asked about.
     */
    function setOverwrite(on: bool, confirmation: var): var {
        return Api.setDnsOverride(ProfilesStore.current, on, confirmation).then(function (outcome) {
            if (!on || !outcome || outcome.status !== "confirmation_required")
                return null;
            return dialog.askToEnableAnyway().then(function (yes) {
                return yes ? dialog.setOverwrite(true, outcome.source) : null;
            });
        });
    }

    /** The question Clash Verge Rev asks before the overwrite replaces the DNS settings a subscription ships with; true for "enable anyway". */
    function askToEnableAnyway(): var {
        return new Promise(function (resolve) {
            dialog._protection = resolve;
            protectionDialog.open();
        });
    }

    /** Where the question is answered for `askToEnableAnyway()`; nothing while none waits. */
    property var _protection: null

    function answerProtection(yes: bool) {
        const answer = dialog._protection;
        if (answer) {
            dialog._protection = null;
            answer(yes);
        }
    }

    // ---- The question, for the self-test ----

    /** Whether the question is open, and what its two buttons say. */
    function smokeProtectionState(): var {
        const ok = protectionDialog.standardButton(Kirigami.Dialog.Ok);
        const cancel = protectionDialog.standardButton(Kirigami.Dialog.Cancel);
        return {
            "open": protectionDialog.visible,
            "title": protectionDialog.title,
            // How wide and high the question is, and whether it lies inside the window.
            "width": protectionDialog.width,
            "height": protectionDialog.height,
            "inside": protectionDialog.x >= -0.5 && protectionDialog.y >= -0.5
                && protectionDialog.x + protectionDialog.width <= protectionDialog.parent.width + 0.5
                && protectionDialog.y + protectionDialog.height <= protectionDialog.parent.height + 0.5,
            "ok": ok ? ok.text : "",
            "cancel": cancel ? cancel.text : "",
            // The question lies above the editor, which stays open under it.
            "overEditor": protectionDialog.visible && visible
        };
    }

    /**
     * Answers the open question as pressing its button does: "enable anyway"
     * accepts the question and "keep disabled" rejects it, as the toolkit's
     * standard buttons do.
     */
    function smokeAnswerProtection(yes: bool) {
        if (yes)
            protectionDialog.accept();
        else
            protectionDialog.reject();
    }

    /** Shows why the backend did not take a file as saved: it is not valid, the check was busy, or it was skipped. */
    function showNotValid(outcome) {
        if (outcome.status === "invalid") {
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

        // The DNS overwrite's switch, for the profile in use; it is saved with the file.
        QQC2.CheckBox {
            id: dnsSwitch
            Layout.fillWidth: true
            visible: dialog.document === "dns"
            enabled: dialog.hasProfile
            text: I18n.t("kde.settings.dnsConfig")
            checked: dialog.dnsEnabled
            onToggled: dialog.dnsEnabled = checked
        }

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

    // What Clash Verge Rev asks before the overwrite replaces the DNS settings
    // a subscription ships with: to enable it all the same, or to keep it off.
    Kirigami.Dialog {
        id: protectionDialog

        // A question is a dialog of its own size, not a band across the window:
        // the message wraps in a column of a fixed width. Kirigami's own prompt
        // has no width to give: its message counts as one line, and the dialog
        // grows with it to the width of the window.
        preferredWidth: Math.min(480, (parent ? parent.width : 900) - Kirigami.Units.largeSpacing * 8)
        padding: Kirigami.Units.largeSpacing
        title: I18n.t("kde.settings.dnsProtectionTitle")
        standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel

        ColumnLayout {
            spacing: Kirigami.Units.largeSpacing

            Kirigami.Icon {
                source: "data-warning"
                Layout.preferredWidth: Kirigami.Units.iconSizes.medium
                Layout.preferredHeight: Kirigami.Units.iconSizes.medium
                Layout.alignment: Qt.AlignTop
            }

            QQC2.Label {
                Layout.fillWidth: true
                Layout.preferredWidth: 400
                Layout.maximumWidth: 400
                wrapMode: Text.WordWrap
                text: I18n.t("kde.settings.dnsProtectionMessage")
            }
        }

        Component.onCompleted: {
            standardButton(Kirigami.Dialog.Ok).text = Qt.binding(function () {
                return I18n.t("kde.settings.dnsProtectionEnable");
            });
            standardButton(Kirigami.Dialog.Cancel).text = Qt.binding(function () {
                return I18n.t("kde.settings.dnsProtectionKeep");
            });
        }
        onAccepted: dialog.answerProtection(true)
        onRejected: dialog.answerProtection(false)
        // Closed in any other way, the question counts as keeping the overwrite off.
        onClosed: dialog.answerProtection(false)
    }
}
