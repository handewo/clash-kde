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
 * One-click migration dialog from an existing Clash Verge Rev installation.
 */
Kirigami.Dialog {
    id: dialog

    property var summary: null
    property bool busy: false
    property string errorMsg: ""

    title: I18n.t("kde.settings.importCvr")
    preferredWidth: 520
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.NoButton

    function loadAndOpen() {
        errorMsg = "";
        pathField.text = "";
        detect(null);
        open();
    }

    function detect(customDir: var) {
        Api.detectClashVergeRevData(customDir).then(function (res) {
            summary = res;
            if (res && res.path && pathField.text.length === 0)
                pathField.text = String(res.path);
        }, function (err) {
            errorMsg = (err && err.detail) ? String(err.detail) : "";
        });
    }

    function runImport() {
        busy = true;
        errorMsg = "";
        Api.importFromClashVergeRev(pathField.text.trim() || null).then(function (report) {
            busy = false;
            Notice.success(I18n.t("kde.settings.importCvr"), I18n.t("kde.m4.cvrImported", { "count": Number(report.copiedFiles || 0) }));
            ProfilesStore.refresh();
            VergeStore.refresh();
            ClashStore.refresh();
            dialog.close();
        }, function (err) {
            busy = false;
            errorMsg = (err && err.detail) ? String(err.detail) : "";
        });
    }

    FolderDialog {
        id: folderDialog
        title: I18n.t("kde.settings.importCvr")
        onAccepted: {
            let s = String(selectedFolder || "");
            if (s.indexOf("file://") === 0)
                s = decodeURIComponent(s.slice(7));
            pathField.text = s;
            dialog.detect(s);
        }
    }

    customFooterActions: [
        Kirigami.Action {
            text: I18n.t("kde.m4.cvrMigrate")
            icon.name: "document-import"
            enabled: !dialog.busy && Boolean(dialog.summary && dialog.summary.found)
            onTriggered: dialog.runImport()
        },
        Kirigami.Action {
            text: I18n.t("kde.profiles.close")
            icon.name: "dialog-close"
            onTriggered: dialog.close()
        }
    ]

    ColumnLayout {
        spacing: Kirigami.Units.mediumSpacing

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: dialog.errorMsg.length > 0
            type: Kirigami.MessageType.Error
            text: dialog.errorMsg
        }

        RowLayout {
            Layout.fillWidth: true
            QQC2.TextField {
                id: pathField
                Layout.fillWidth: true
                onEditingFinished: dialog.detect(text.trim() || null)
            }
            QQC2.Button {
                text: I18n.t("kde.m4.browse")
                onClicked: folderDialog.open()
            }
        }

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: dialog.summary !== null
            type: (dialog.summary && dialog.summary.found) ? Kirigami.MessageType.Positive : Kirigami.MessageType.Information
            text: (dialog.summary && dialog.summary.found)
                ? I18n.t("kde.m4.cvrFound", { "profiles": dialog.summary.profileCount })
                : I18n.t("kde.m4.cvrNotFound")
        }
    }
}
