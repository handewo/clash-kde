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
 * Brings a Clash Verge Rev installation into this application: its profiles
 * and its settings. The dialog looks for the installation, and imports it on
 * request. What is imported is what the application shows from then on, and
 * what it keeps; the rest that the files decide — the running core's
 * configuration, TUN mode, the system proxy — is set up when the application
 * starts, so it starts again after an import.
 */
Kirigami.Dialog {
    id: dialog

    property var summary: null
    property bool busy: false
    property string errorMsg: ""

    /**
     * Whether the application starts again once the files are imported. The
     * headless self-test, which has to go on itself, turns it off.
     */
    property bool restarts: true

    /** Whether there is something to import and no import is running. */
    readonly property bool canImport: !busy && Boolean(summary && summary.found)

    title: I18n.t("kde.settings.importCvr")
    preferredWidth: 520
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.NoButton

    /** Opens the dialog on whatever it finds by default; the promise says when it has looked. */
    function loadAndOpen(): var {
        errorMsg = "";
        pathField.text = "";
        open();
        return detect(null);
    }

    /** Looks for an installation in `customDir`, or where one is to be expected; the promise says what was found. */
    function detect(customDir: var): var {
        return Api.detectClashVergeRevData(customDir).then(function (res) {
            summary = res;
            if (res && res.path && pathField.text.length === 0)
                pathField.text = String(res.path);
            return res;
        }, function (err) {
            errorMsg = (err && err.detail) ? String(err.detail) : "";
            return null;
        });
    }

    /** Imports what the path names, as the button does; the promise says when that is over, with the report of it. */
    function runImport(): var {
        busy = true;
        errorMsg = "";
        return Api.importFromClashVergeRev(pathField.text.trim() || null).then(function (report) {
            busy = false;
            Notice.success(I18n.t("kde.settings.importCvr"), I18n.t("kde.m4.cvrImported", { "count": Number(report.copiedFiles || 0) }));
            // Shown at once, for the moment before the application starts again.
            return Promise.all([ProfilesStore.refresh(), VergeStore.refresh(), ClashStore.refresh()]).then(function () {
                return report;
            });
        }, function (err) {
            busy = false;
            errorMsg = (err && err.detail) ? String(err.detail) : "";
            return null;
        }).then(function (report) {
            if (report)
                dialog.close();
            return report;
        });
    }

    /** Hook of the headless self-test: looks for an installation in `dir`, as choosing the folder with "Browse" does. */
    function smokePointAt(dir: string): var {
        pathField.text = dir;
        return detect(dir);
    }

    // How long the notice of the import has on show before the window goes.
    readonly property Timer restartTimer: Timer {
        interval: 1500
        repeat: false
        onTriggered: Api.restartApp().then(null, function (err) {
            Notice.error(I18n.t("kde.settings.importCvr"), (err && err.detail) ? String(err.detail) : "");
        })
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
            enabled: dialog.canImport
            onTriggered: {
                dialog.runImport().then(function (report) {
                    // A moment for the notice, then the application starts again with what was imported.
                    if (report && dialog.restarts)
                        dialog.restartTimer.start();
                });
            }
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
