// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Profiles page: URL import, local/remote profile creation and editing,
 * subscription cards with usage/expiry, activation, reorder, deletion, a
 * syntax-highlighted YAML/Script editor with inline validation, the files kept
 * next to each profile (rules, proxies, proxy groups, config and script
 * extension), the global config and script extension, reloading the
 * configuration, and the runtime config viewer.
 */
Kirigami.ScrollablePage {
    id: page

    title: I18n.t("kde.nav.profiles")

    property string pendingDeleteUid: ""
    property string pendingDeleteName: ""

    actions: [
        Kirigami.Action {
            text: I18n.t("kde.profiles.newProfile")
            icon.name: "list-add"
            onTriggered: profileFormDialog.openNew()
        },
        Kirigami.Action {
            text: I18n.t("kde.m4.shareImport")
            icon.name: "download"
            onTriggered: shareImportDialog.openFresh()
        },
        Kirigami.Action {
            text: I18n.t("kde.profiles.updateAll")
            icon.name: "view-refresh"
            enabled: !ProfilesStore.busy
            onTriggered: ProfilesStore.updateAll()
        },
        Kirigami.Action {
            text: I18n.t("kde.profiles.reactivate")
            icon.name: "system-reboot"
            tooltip: I18n.t("kde.profiles.reloadTip")
            enabled: !ProfilesStore.busy
            onTriggered: ProfilesStore.reactivate()
        },
        Kirigami.Action {
            text: I18n.t("kde.m4.scriptLogs")
            icon.source: AppIcons.scriptLogs
            onTriggered: scriptLogsDialog.loadAndOpen()
        },
        Kirigami.Action {
            text: I18n.t("kde.profiles.viewRuntime")
            icon.name: "run-build-configure"
            onTriggered: codeEditor.openRuntimeViewer()
        }
    ]

    // Hooks of the headless self-test (`--smoke`): it captures the profile form.
    function smokeOpenDialog() {
        profileFormDialog.openNew();
    }

    function smokeCloseDialog() {
        profileFormDialog.close();
    }

    function smokeIsDialogOpen(): bool {
        return profileFormDialog.visible;
    }

    /** Hook of the headless self-test (`--smoke`): the page's editor dialog. */
    function smokeEditor(): var {
        return codeEditor;
    }

    function formatUpdated(unixSecs: var): string {
        if (!unixSecs || Number(unixSecs) <= 0)
            return I18n.t("kde.profiles.neverUpdated");
        const d = new Date(Number(unixSecs) * 1000);
        return I18n.t("kde.profiles.updatedAgo", {
            "time": Qt.formatDateTime(d, "yyyy-MM-dd hh:mm")
        });
    }

    function formatExpiry(unixSecs: var): string {
        if (!unixSecs || Number(unixSecs) <= 0)
            return "";
        const d = new Date(Number(unixSecs) * 1000);
        return I18n.t("kde.profiles.expiresOn", {
            "date": Qt.formatDate(d, "yyyy-MM-dd")
        });
    }

    /** The file a profile keeps for `kind`: rules, proxies, groups, merge or script. "" when it has none. */
    function extensionUid(item: var, kind: string): string {
        const option = (item && item.option) ? item.option : null;
        return (option && option[kind]) ? String(option[kind]) : "";
    }

    /**
     * Opens one of the files kept next to a profile: its rules, proxies or
     * proxy groups, which add to what the profile itself has or take out of
     * it, or the configuration or script that extends it. A subscription's
     * own file is replaced on every update; these are not.
     */
    function openExtension(item: var, kind: string) {
        const uid = extensionUid(item, kind);
        if (uid.length === 0)
            return;
        const name = String(item.name || item.uid || "");
        if (kind === "merge" || kind === "script") {
            const isScript = kind === "script";
            const entry = isScript ? I18n.t("profiles.components.menu.extendScript") : I18n.t("profiles.components.menu.extendConfig");
            codeEditor.openExtension(uid, entry + " — " + name, isScript ? "profileScript" : "profileMerge");
            return;
        }
        const entry = kind === "rules" ? I18n.t("profiles.components.menu.editRules")
            : (kind === "proxies" ? I18n.t("profiles.components.menu.editProxies") : I18n.t("profiles.components.menu.editGroups"));
        const hint = kind === "rules" ? I18n.t("kde.profiles.rulesHint")
            : (kind === "proxies" ? I18n.t("kde.profiles.proxiesHint") : I18n.t("kde.profiles.groupsHint"));
        codeEditor.openFile(uid, entry + " — " + name, "YAML", hint);
    }

    header: QQC2.ToolBar {
        contentItem: RowLayout {
            spacing: Kirigami.Units.smallSpacing

            QQC2.TextField {
                id: importUrlField
                Layout.fillWidth: true
                placeholderText: I18n.t("kde.profiles.importPlaceholder")
                onAccepted: {
                    if (text.trim().length > 0 && !ProfilesStore.busy) {
                        ProfilesStore.importUrl(text).then(function () {
                            importUrlField.text = "";
                        }).catch(function () {});
                    }
                }
            }

            QQC2.Button {
                text: I18n.t("kde.profiles.importAction")
                icon.name: "download"
                enabled: importUrlField.text.trim().length > 0 && !ProfilesStore.busy
                onClicked: {
                    ProfilesStore.importUrl(importUrlField.text).then(function () {
                        importUrlField.text = "";
                    }).catch(function () {});
                }
            }
        }
    }

    ColumnLayout {
        width: page.width - page.leftPadding - page.rightPadding
        spacing: Kirigami.Units.largeSpacing

        // Empty state
        Kirigami.PlaceholderMessage {
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.gridUnit * 2
            visible: ProfilesStore.selectableItems.length === 0
            icon.name: "document-multiple"
            text: I18n.t("kde.profiles.noProfiles")
            explanation: I18n.t("kde.profiles.noProfilesHint")
            helpfulAction: Kirigami.Action {
                text: I18n.t("kde.profiles.newProfile")
                icon.name: "list-add"
                onTriggered: profileFormDialog.openNew()
            }
        }

        // Profile cards grid
        GridLayout {
            Layout.fillWidth: true
            visible: ProfilesStore.selectableItems.length > 0
            columns: Math.max(1, Math.min(3, Math.floor(Math.max(320, page.width - Kirigami.Units.largeSpacing * 4) / 310)))
            columnSpacing: Kirigami.Units.mediumSpacing
            rowSpacing: Kirigami.Units.mediumSpacing

            Repeater {
                model: ProfilesStore.selectableItems

                delegate: Rectangle {
                    id: card
                    required property var modelData
                    required property int index

                    readonly property string uid: String(modelData.uid || "")
                    readonly property string profileName: String(modelData.name || modelData.uid || I18n.t("kde.toolbar.unnamedProfile"))
                    readonly property string profileType: String(modelData.type || "local")
                    readonly property bool isActive: ProfilesStore.current === uid
                    readonly property bool isRemote: profileType === "remote"
                    readonly property bool isUpdating: ProfilesStore.isUpdating(uid)
                    readonly property var extra: modelData.extra || null
                    readonly property real usedBytes: extra ? (Number(extra.upload || 0) + Number(extra.download || 0)) : 0
                    readonly property real totalBytes: extra ? Number(extra.total || 0) : 0
                    readonly property bool hasUsage: totalBytes > 0

                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: cardCol.implicitHeight + Kirigami.Units.largeSpacing * 2
                    radius: Kirigami.Units.cornerRadius
                    color: isActive
                        ? Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, 0.12)
                        : Kirigami.Theme.alternateBackgroundColor
                    border.width: isActive ? 2 : 1
                    border.color: isActive
                        ? Kirigami.Theme.highlightColor
                        : Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.14)

                    TapHandler {
                        acceptedButtons: Qt.LeftButton
                        onTapped: {
                            if (!card.isActive)
                                ProfilesStore.select(card.uid);
                        }
                    }

                    TapHandler {
                        acceptedButtons: Qt.RightButton
                        onTapped: cardContextMenu.popup()
                    }

                    QQC2.Menu {
                        id: cardContextMenu

                        QQC2.MenuItem {
                            text: I18n.t("kde.profiles.edit")
                            icon.name: "configure"
                            onTriggered: profileFormDialog.openEdit(card.modelData)
                        }
                        QQC2.MenuItem {
                            text: I18n.t("kde.profiles.editYaml")
                            icon.name: "document-edit"
                            onTriggered: codeEditor.openForProfile(card.uid, card.profileName, "YAML")
                        }

                        // Kept next to the profile, and kept when it updates: what it puts
                        // in front of and behind its own rules, nodes and groups, and what
                        // extends its configuration. Each only for a profile given that file.
                        QQC2.MenuSeparator {}
                        QQC2.MenuItem {
                            text: I18n.t("profiles.components.menu.editRules")
                            icon.source: AppIcons.rules
                            icon.color: Kirigami.Theme.textColor
                            enabled: page.extensionUid(card.modelData, "rules").length > 0
                            onTriggered: page.openExtension(card.modelData, "rules")
                        }
                        QQC2.MenuItem {
                            text: I18n.t("profiles.components.menu.editProxies")
                            icon.name: "globe-symbolic"
                            enabled: page.extensionUid(card.modelData, "proxies").length > 0
                            onTriggered: page.openExtension(card.modelData, "proxies")
                        }
                        QQC2.MenuItem {
                            text: I18n.t("profiles.components.menu.editGroups")
                            icon.name: "view-group"
                            enabled: page.extensionUid(card.modelData, "groups").length > 0
                            onTriggered: page.openExtension(card.modelData, "groups")
                        }
                        QQC2.MenuItem {
                            text: I18n.t("profiles.components.menu.extendConfig")
                            icon.name: "vcs-merge"
                            enabled: page.extensionUid(card.modelData, "merge").length > 0
                            onTriggered: page.openExtension(card.modelData, "merge")
                        }
                        QQC2.MenuItem {
                            text: I18n.t("profiles.components.menu.extendScript")
                            icon.source: AppIcons.script
                            icon.color: Kirigami.Theme.textColor
                            enabled: page.extensionUid(card.modelData, "script").length > 0
                            onTriggered: page.openExtension(card.modelData, "script")
                        }

                        QQC2.MenuSeparator {}
                        QQC2.MenuItem {
                            visible: card.isRemote
                            text: I18n.t("kde.profiles.update")
                            icon.name: "view-refresh"
                            enabled: !card.isUpdating
                            onTriggered: ProfilesStore.updateOne(card.uid, card.profileName)
                        }
                        QQC2.MenuItem {
                            visible: card.isRemote && Boolean(card.modelData.url)
                            text: I18n.t("kde.m4.qrTitle")
                            icon.name: "view-barcode-qr"
                            onTriggered: qrDialog.openFor(card.profileName, String(card.modelData.url || ""))
                        }
                        // Only a subscription has the entries above this line.
                        QQC2.MenuSeparator {
                            visible: card.isRemote
                        }
                        QQC2.MenuItem {
                            text: I18n.t("kde.profiles.delete")
                            icon.name: "edit-delete"
                            onTriggered: {
                                page.pendingDeleteUid = card.uid;
                                page.pendingDeleteName = card.profileName;
                                deleteConfirmDialog.open();
                            }
                        }
                    }

                    ColumnLayout {
                        id: cardCol
                        anchors.fill: parent
                        anchors.margins: Kirigami.Units.largeSpacing
                        spacing: Kirigami.Units.smallSpacing

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Kirigami.Units.smallSpacing

                            Kirigami.Icon {
                                visible: card.isActive
                                Layout.preferredWidth: 16
                                Layout.preferredHeight: 16
                                source: "checkmark"
                                color: Kirigami.Theme.highlightColor
                            }

                            Kirigami.Heading {
                                Layout.fillWidth: true
                                level: 4
                                elide: Text.ElideRight
                                text: card.profileName

                                TapHandler {
                                    onDoubleTapped: profileFormDialog.openEdit(card.modelData)
                                }
                            }

                            Rectangle {
                                implicitWidth: kindLbl.implicitWidth + 10
                                implicitHeight: kindLbl.implicitHeight + 4
                                radius: 4
                                color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.08)

                                QQC2.Label {
                                    id: kindLbl
                                    anchors.centerIn: parent
                                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                                    text: card.isRemote ? I18n.t("kde.profiles.remote") : I18n.t("kde.profiles.local")
                                }
                            }
                        }

                        QQC2.Label {
                            Layout.fillWidth: true
                            visible: Boolean(card.modelData.desc)
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            color: Kirigami.Theme.disabledTextColor
                            elide: Text.ElideRight
                            text: card.modelData.desc ? String(card.modelData.desc) : ""
                        }

                        QQC2.Label {
                            Layout.fillWidth: true
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            color: Kirigami.Theme.disabledTextColor
                            text: page.formatUpdated(card.modelData.updated)
                        }

                        // Usage progress & expiry for remote subscriptions with userinfo
                        ColumnLayout {
                            Layout.fillWidth: true
                            visible: card.hasUsage
                            spacing: 2

                            QQC2.ProgressBar {
                                Layout.fillWidth: true
                                from: 0
                                to: Math.max(1, card.totalBytes)
                                value: Math.min(card.totalBytes, card.usedBytes)
                            }

                            RowLayout {
                                Layout.fillWidth: true

                                QQC2.Label {
                                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                                    color: Kirigami.Theme.disabledTextColor
                                    text: I18n.t("kde.profiles.usage", {
                                        "used": Traffic.formatBytes(card.usedBytes),
                                        "total": Traffic.formatBytes(card.totalBytes)
                                    })
                                }

                                Item {
                                    Layout.fillWidth: true
                                }

                                QQC2.Label {
                                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                                    color: Kirigami.Theme.disabledTextColor
                                    text: card.extra ? page.formatExpiry(card.extra.expire) : ""
                                }
                            }
                        }

                        // Action strip
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            QQC2.ToolButton {
                                visible: card.isRemote
                                icon.name: "view-refresh"
                                enabled: !card.isUpdating
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: I18n.t("kde.profiles.update")
                                onClicked: ProfilesStore.updateOne(card.uid, card.profileName)
                            }

                            QQC2.ToolButton {
                                icon.name: "configure"
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: I18n.t("kde.profiles.edit")
                                onClicked: profileFormDialog.openEdit(card.modelData)
                            }

                            QQC2.ToolButton {
                                icon.name: "document-edit"
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: I18n.t("kde.profiles.editYaml")
                                onClicked: codeEditor.openForProfile(card.uid, card.profileName, "YAML")
                            }

                            QQC2.ToolButton {
                                visible: card.isRemote && Boolean(card.modelData.url)
                                icon.name: "view-barcode-qr"
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: I18n.t("kde.m4.qrTitle")
                                onClicked: qrDialog.openFor(card.profileName, String(card.modelData.url || ""))
                            }

                            QQC2.ToolButton {
                                icon.name: "go-up"
                                enabled: card.index > 0
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: I18n.t("kde.profiles.moveUp")
                                onClicked: {
                                    const target = ProfilesStore.selectableItems[card.index - 1];
                                    if (target && target.uid)
                                        ProfilesStore.reorder(card.uid, String(target.uid));
                                }
                            }

                            QQC2.ToolButton {
                                icon.name: "go-down"
                                enabled: card.index < ProfilesStore.selectableItems.length - 1
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: I18n.t("kde.profiles.moveDown")
                                onClicked: {
                                    const target = ProfilesStore.selectableItems[card.index + 1];
                                    if (target && target.uid)
                                        ProfilesStore.reorder(card.uid, String(target.uid));
                                }
                            }

                            Item {
                                Layout.fillWidth: true
                            }

                            QQC2.ToolButton {
                                icon.name: "edit-delete"
                                QQC2.ToolTip.visible: hovered
                                QQC2.ToolTip.text: I18n.t("kde.profiles.delete")
                                onClicked: {
                                    page.pendingDeleteUid = card.uid;
                                    page.pendingDeleteName = card.profileName;
                                    deleteConfirmDialog.open();
                                }
                            }
                        }
                    }
                }
            }
        }

        // Global extensions (Merge / Script)
        ColumnLayout {
            Layout.fillWidth: true
            visible: ProfilesStore.enhancementItems.length > 0
            spacing: Kirigami.Units.smallSpacing

            Kirigami.Heading {
                level: 4
                text: I18n.t("kde.profiles.enhancements")
            }

            GridLayout {
                Layout.fillWidth: true
                columns: Math.max(1, Math.min(2, Math.floor(Math.max(320, page.width - Kirigami.Units.largeSpacing * 4) / 310)))
                columnSpacing: Kirigami.Units.mediumSpacing
                rowSpacing: Kirigami.Units.mediumSpacing

                Repeater {
                    model: ProfilesStore.enhancementItems

                    delegate: Rectangle {
                        id: extCard
                        required property var modelData
                        readonly property string uid: String(modelData.uid || "")
                        readonly property bool isScript: modelData.type === "script"

                        Layout.fillWidth: true
                        implicitHeight: extRow.implicitHeight + Kirigami.Units.largeSpacing * 2
                        radius: Kirigami.Units.cornerRadius
                        color: Kirigami.Theme.alternateBackgroundColor
                        border.width: 1
                        border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.14)

                        RowLayout {
                            id: extRow
                            anchors.fill: parent
                            anchors.margins: Kirigami.Units.largeSpacing
                            spacing: Kirigami.Units.smallSpacing

                            Kirigami.Icon {
                                Layout.preferredWidth: 20
                                Layout.preferredHeight: 20
                                source: extCard.isScript ? AppIcons.script : "vcs-merge"
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                QQC2.Label {
                                    font.bold: true
                                    text: extCard.isScript ? I18n.t("kde.profiles.script") : I18n.t("kde.profiles.merge")
                                }

                                QQC2.Label {
                                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                                    color: Kirigami.Theme.disabledTextColor
                                    text: extCard.modelData.file ? String(extCard.modelData.file) : extCard.uid
                                }
                            }

                            QQC2.Button {
                                text: I18n.t("kde.profiles.editYaml")
                                icon.name: "document-edit"
                                onClicked: codeEditor.openExtension(
                                    extCard.uid,
                                    extCard.isScript ? I18n.t("kde.profiles.script") : I18n.t("kde.profiles.merge"),
                                    extCard.isScript ? "globalScript" : "globalMerge"
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    // ---- New / Edit Profile Dialog ----
    Kirigami.Dialog {
        id: profileFormDialog

        property bool editing: false
        property string editingUid: ""

        title: editing ? I18n.t("kde.profiles.dialogEditTitle") : I18n.t("kde.profiles.dialogNewTitle")
        preferredWidth: 480
        padding: Kirigami.Units.largeSpacing
        standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel

        function openNew() {
            editing = false;
            editingUid = "";
            typeCombo.currentIndex = 0; // Local
            nameField.text = "";
            descField.text = "";
            urlField.text = "";
            userAgentField.text = "";
            intervalSpin.value = 1440;
            withProxyCheck.checked = true;
            selfProxyCheck.checked = false;
            allowInvalidCertsCheck.checked = false;
            yamlField.text = "proxies: []\nproxy-groups: []\nrules:\n  - MATCH,DIRECT\n";
            open();
        }

        function openEdit(item: var) {
            editing = true;
            editingUid = String(item.uid || "");
            typeCombo.currentIndex = (item.type === "remote") ? 1 : 0;
            nameField.text = item.name ? String(item.name) : "";
            descField.text = item.desc ? String(item.desc) : "";
            urlField.text = item.url ? String(item.url) : "";
            const opt = item.option || {};
            userAgentField.text = opt.user_agent ? String(opt.user_agent) : "";
            intervalSpin.value = opt.update_interval ? Number(opt.update_interval) : 1440;
            withProxyCheck.checked = opt.with_proxy !== undefined ? Boolean(opt.with_proxy) : true;
            selfProxyCheck.checked = Boolean(opt.self_proxy);
            allowInvalidCertsCheck.checked = Boolean(opt.danger_accept_invalid_certs);
            yamlField.text = "";
            open();
            nameField.forceActiveFocus();
            nameField.selectAll();
        }

        onAccepted: {
            const kind = typeCombo.currentIndex === 1 ? "remote" : "local";
            const remoteOpt = {
                "update_interval": intervalSpin.value,
                "with_proxy": withProxyCheck.checked,
                "self_proxy": selfProxyCheck.checked,
                "danger_accept_invalid_certs": allowInvalidCertsCheck.checked
            };
            if (userAgentField.text.trim().length > 0)
                remoteOpt.user_agent = userAgentField.text.trim();

            if (editing) {
                const patch = {
                    "name": nameField.text.trim(),
                    "desc": descField.text.trim()
                };
                if (kind === "remote") {
                    patch.url = urlField.text.trim();
                    patch.option = remoteOpt;
                }
                ProfilesStore.patchItem(editingUid, patch).catch(function () {});
            } else {
                const payload = {
                    "type": kind,
                    "name": nameField.text.trim() || (kind === "remote" ? I18n.t("kde.profiles.defaultRemoteName") : I18n.t("kde.profiles.defaultLocalName")),
                    "desc": descField.text.trim()
                };
                if (kind === "remote") {
                    payload.url = urlField.text.trim();
                    payload.option = remoteOpt;
                }
                const initialYaml = kind === "local" ? yamlField.text : null;
                ProfilesStore.createItem(payload, initialYaml).catch(function () {});
            }
        }

        Kirigami.FormLayout {
            QQC2.ComboBox {
                id: typeCombo
                Kirigami.FormData.label: I18n.t("kde.profiles.fieldType")
                Layout.fillWidth: true
                enabled: !profileFormDialog.editing
                model: [I18n.t("kde.profiles.local"), I18n.t("kde.profiles.remote")]
            }

            QQC2.TextField {
                id: nameField
                Kirigami.FormData.label: I18n.t("kde.profiles.fieldName")
                Layout.fillWidth: true
                onAccepted: profileFormDialog.accept()
            }

            QQC2.TextField {
                id: descField
                Kirigami.FormData.label: I18n.t("kde.profiles.fieldDesc")
                Layout.fillWidth: true
                onAccepted: profileFormDialog.accept()
            }

            QQC2.TextField {
                id: urlField
                visible: typeCombo.currentIndex === 1
                Kirigami.FormData.label: I18n.t("kde.profiles.fieldUrl")
                Layout.fillWidth: true
                onAccepted: profileFormDialog.accept()
            }

            QQC2.TextField {
                id: userAgentField
                visible: typeCombo.currentIndex === 1
                Kirigami.FormData.label: "User-Agent:"
                placeholderText: "clash-verge/v2.6.0"
                Layout.fillWidth: true
            }

            QQC2.SpinBox {
                id: intervalSpin
                visible: typeCombo.currentIndex === 1
                Kirigami.FormData.label: I18n.t("kde.profiles.fieldInterval")
                Layout.fillWidth: true
                from: 0
                to: 100800
                stepSize: 60
                editable: true
            }

            QQC2.CheckBox {
                id: withProxyCheck
                visible: typeCombo.currentIndex === 1
                Kirigami.FormData.label: I18n.t("kde.profiles.fetchOptions") + I18n.colon
                text: I18n.t("kde.profiles.fetchWithSystemProxy")
            }

            QQC2.CheckBox {
                id: selfProxyCheck
                visible: typeCombo.currentIndex === 1
                text: I18n.t("kde.profiles.fetchWithCoreProxy")
            }

            QQC2.CheckBox {
                id: allowInvalidCertsCheck
                visible: typeCombo.currentIndex === 1
                text: I18n.t("kde.profiles.allowInvalidCerts")
            }

            QQC2.ScrollView {
                visible: !profileFormDialog.editing && typeCombo.currentIndex === 0
                Kirigami.FormData.label: I18n.t("kde.profiles.fieldYaml")
                Layout.fillWidth: true
                Layout.preferredHeight: 160

                QQC2.TextArea {
                    id: yamlField
                    font.family: "monospace"
                }
            }
        }
    }

    // ---- Delete Confirmation ----
    Kirigami.PromptDialog {
        id: deleteConfirmDialog
        title: I18n.t("kde.profiles.deleteConfirmTitle")
        subtitle: I18n.t("kde.profiles.deleteConfirmBody", { "name": page.pendingDeleteName })
        standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel
        onAccepted: {
            if (page.pendingDeleteUid.length > 0)
                ProfilesStore.deleteItem(page.pendingDeleteUid).catch(function () {});
        }
    }

    // ---- YAML / Script Editor & Runtime Config Viewer ----
    CodeEditorDialog {
        id: codeEditor
    }

    // ---- Share-Link Import Dialog ----
    Kirigami.Dialog {
        id: shareImportDialog
        title: I18n.t("kde.m4.shareImport")
        preferredWidth: 560
        padding: Kirigami.Units.largeSpacing
        standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel

        function openFresh() {
            shareNameField.text = I18n.t("kde.profiles.defaultImportName");
            shareLinksArea.text = "";
            open();
        }

        onAccepted: {
            const raw = shareLinksArea.text.trim();
            if (raw.length === 0)
                return;
            Api.parseShareLinks(raw).then(function (parsed) {
                return ProfilesStore.createItem({
                    "type": "local",
                    "name": shareNameField.text.trim() || I18n.t("kde.profiles.defaultImportName"),
                    "desc": I18n.t("kde.proxies.nodeCount", { "count": parsed.count })
                }, parsed.yaml);
            }).then(function () {
                Notice.success(I18n.t("kde.m4.shareImport"), "");
            }, function (err) {
                Notice.error(I18n.t("kde.m4.shareImport"), (err && err.detail) ? String(err.detail) : "");
            });
        }

        ColumnLayout {
            spacing: Kirigami.Units.smallSpacing

            QQC2.TextField {
                id: shareNameField
                Layout.fillWidth: true
                placeholderText: I18n.t("kde.profiles.fieldName")
            }

            QQC2.ScrollView {
                Layout.fillWidth: true
                Layout.preferredHeight: 200

                QQC2.TextArea {
                    id: shareLinksArea
                    font.family: "monospace"
                    placeholderText: I18n.t("kde.m4.sharePlaceholder")
                    wrapMode: TextEdit.WrapAnywhere
                }
            }
        }
    }

    // ---- QR Share Dialog ----
    Kirigami.Dialog {
        id: qrDialog
        property string shareName: ""
        property string shareUrl: ""
        property string svgDataUri: ""
        property string errorMsg: ""

        title: I18n.t("kde.m4.qrTitle") + (shareName ? (" — " + shareName) : "")
        preferredWidth: 360
        padding: Kirigami.Units.largeSpacing
        standardButtons: Kirigami.Dialog.Close

        function openFor(name: string, url: string) {
            shareName = name;
            shareUrl = url;
            svgDataUri = "";
            errorMsg = "";
            open();
            Api.encodeQrSvg(url).then(function (svg) {
                svgDataUri = "data:image/svg+xml;utf8," + encodeURIComponent(String(svg));
            }, function (err) {
                errorMsg = (err && err.detail) ? String(err.detail) : "";
            });
        }

        ColumnLayout {
            spacing: Kirigami.Units.mediumSpacing

            Kirigami.InlineMessage {
                Layout.fillWidth: true
                visible: qrDialog.errorMsg.length > 0
                type: Kirigami.MessageType.Error
                text: qrDialog.errorMsg
            }

            Image {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 240
                Layout.preferredHeight: 240
                visible: qrDialog.svgDataUri.length > 0
                fillMode: Image.PreserveAspectFit
                smooth: false
                source: qrDialog.svgDataUri
            }

            QQC2.Label {
                Layout.fillWidth: true
                font.pointSize: Kirigami.Theme.smallFont.pointSize
                color: Kirigami.Theme.disabledTextColor
                elide: Text.ElideMiddle
                text: qrDialog.shareUrl
            }
        }
    }

    // ---- Script Logs Viewer ----
    Kirigami.Dialog {
        id: scriptLogsDialog
        property var entries: []

        title: I18n.t("kde.m4.scriptLogs")
        preferredWidth: 600
        preferredHeight: 420
        padding: Kirigami.Units.largeSpacing
        standardButtons: Kirigami.Dialog.Close

        function loadAndOpen() {
            entries = [];
            open();
            Api.getRuntimeLogs().then(function (map) {
                const flat = [];
                if (map && typeof map === "object") {
                    const keys = Object.keys(map);
                    for (let i = 0; i < keys.length; ++i) {
                        const arr = map[keys[i]];
                        if (arr && typeof arr.length === "number") {
                            for (let j = 0; j < arr.length; ++j)
                                flat.push("[" + keys[i] + "] " + JSON.stringify(arr[j]));
                        }
                    }
                }
                entries = flat;
            }).catch(function () {});
        }

        QQC2.ScrollView {
            Layout.preferredHeight: 320

            ListView {
                id: scriptLogList
                clip: true
                model: scriptLogsDialog.entries

                Kirigami.PlaceholderMessage {
                    anchors.centerIn: parent
                    visible: scriptLogList.count === 0
                    text: I18n.t("kde.m4.noScriptLogs")
                }

                delegate: QQC2.Label {
                    required property string modelData
                    width: scriptLogList.width - 12
                    font.family: "monospace"
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    wrapMode: Text.WrapAnywhere
                    text: modelData
                }
            }
        }
    }
}
