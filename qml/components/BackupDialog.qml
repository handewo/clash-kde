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
 * Backup & WebDAV dialog: local backup archives (create/restore/export/import/
 * delete), WebDAV configuration & remote sync, and automatic backup schedule.
 */
Kirigami.Dialog {
    id: dialog

    property int activeTab: 0 // 0 = Local, 1 = WebDAV, 2 = Auto
    property var localFiles: []
    property var webdavFiles: []
    property bool busy: false
    property string pendingExportFile: ""

    title: I18n.t("kde.settings.backupConfig")
    preferredWidth: 620
    preferredHeight: 520
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Close

    function loadAndOpen() {
        const cfg = VergeStore.config || {};
        webdavUrl.text = cfg.webdav_url ? String(cfg.webdav_url) : "";
        webdavUser.text = cfg.webdav_username ? String(cfg.webdav_username) : "";
        webdavPass.text = cfg.webdav_password ? String(cfg.webdav_password) : "";
        autoOnChangeCheck.checked = cfg.auto_backup_on_change !== undefined ? Boolean(cfg.auto_backup_on_change) : true;
        autoScheduleCheck.checked = Boolean(cfg.enable_auto_backup_schedule);
        autoIntervalSpin.value = Number(cfg.auto_backup_interval_hours || 24);
        refreshLocal();
        open();
    }

    function _toLocalPath(fileUrl: url): string {
        let s = String(fileUrl || "");
        if (s.indexOf("file://") === 0)
            s = decodeURIComponent(s.slice(7));
        return s;
    }

    function refreshLocal() {
        Api.listLocalBackup().then(function (list) {
            localFiles = (list && typeof list.length === "number") ? list : [];
        }).catch(function () {
            localFiles = [];
        });
    }

    function refreshWebdav() {
        busy = true;
        Api.listWebdavBackup().then(function (list) {
            busy = false;
            webdavFiles = (list && typeof list.length === "number") ? list : [];
        }, function (err) {
            busy = false;
            Notice.error(I18n.t("kde.m4.backupWebdav"), (err && err.detail) ? String(err.detail) : "");
        });
    }

    FileDialog {
        id: importFileDialog
        title: I18n.t("kde.m4.importBackup")
        nameFilters: [I18n.t("kde.backup.fileFilter"), I18n.t("kde.backup.allFilesFilter")]
        onAccepted: {
            const path = dialog._toLocalPath(selectedFile);
            Api.importLocalBackup(path).then(function () {
                Notice.success(I18n.t("kde.m4.importBackup"), "");
                dialog.refreshLocal();
            }, function (err) {
                Notice.error(I18n.t("kde.m4.importBackup"), (err && err.detail) ? String(err.detail) : "");
            });
        }
    }

    FileDialog {
        id: exportFileDialog
        title: I18n.t("kde.m4.exportBackup")
        fileMode: FileDialog.SaveFile
        nameFilters: [I18n.t("kde.backup.fileFilter")]
        onAccepted: {
            const path = dialog._toLocalPath(selectedFile);
            Api.exportLocalBackup(dialog.pendingExportFile, path).then(function () {
                Notice.success(I18n.t("kde.m4.exportBackup"), path);
            }, function (err) {
                Notice.error(I18n.t("kde.m4.exportBackup"), (err && err.detail) ? String(err.detail) : "");
            });
        }
    }

    ColumnLayout {
        spacing: Kirigami.Units.mediumSpacing

        RowLayout {
            Layout.fillWidth: true
            spacing: 4

            QQC2.ToolButton {
                text: I18n.t("kde.m4.backupLocal")
                checkable: true
                autoExclusive: true
                checked: dialog.activeTab === 0
                onClicked: { dialog.activeTab = 0; dialog.refreshLocal(); }
            }
            QQC2.ToolButton {
                text: I18n.t("kde.m4.backupWebdav")
                checkable: true
                autoExclusive: true
                checked: dialog.activeTab === 1
                onClicked: dialog.activeTab = 1
            }
            QQC2.ToolButton {
                text: I18n.t("kde.m4.backupAuto")
                checkable: true
                autoExclusive: true
                checked: dialog.activeTab === 2
                onClicked: dialog.activeTab = 2
            }
        }

        // ---- Tab 0: Local Backups ----
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: dialog.activeTab === 0
            spacing: Kirigami.Units.smallSpacing

            RowLayout {
                Layout.fillWidth: true
                QQC2.Button {
                    text: I18n.t("kde.m4.createBackup")
                    icon.name: "document-save"
                    enabled: !dialog.busy
                    onClicked: {
                        dialog.busy = true;
                        Api.createLocalBackup().then(function () {
                            dialog.busy = false;
                            Notice.success(I18n.t("kde.m4.createBackup"), "");
                            dialog.refreshLocal();
                        }, function (err) {
                            dialog.busy = false;
                            Notice.error(I18n.t("kde.m4.createBackup"), (err && err.detail) ? String(err.detail) : "");
                        });
                    }
                }
                QQC2.Button {
                    text: I18n.t("kde.m4.importBackup")
                    icon.name: "document-import"
                    onClicked: importFileDialog.open()
                }
                Item { Layout.fillWidth: true }
                QQC2.ToolButton {
                    icon.name: "view-refresh"
                    onClicked: dialog.refreshLocal()
                }
            }

            QQC2.ScrollView {
                Layout.fillWidth: true
                Layout.preferredHeight: 310

                ListView {
                    id: localList
                    clip: true
                    model: dialog.localFiles

                    delegate: RowLayout {
                        id: localRow
                        required property var modelData
                        width: localList.width - 8
                        spacing: Kirigami.Units.smallSpacing

                        QQC2.Label {
                            Layout.fillWidth: true
                            elide: Text.ElideMiddle
                            text: String(localRow.modelData.filename || "")
                        }

                        QQC2.Button {
                            text: I18n.t("kde.m4.restore")
                            onClicked: Api.restoreLocalBackup(String(localRow.modelData.filename || "")).then(function () {
                                Notice.success(I18n.t("kde.m4.restore"), "");
                            }, function (err) {
                                Notice.error(I18n.t("kde.m4.restore"), (err && err.detail) ? String(err.detail) : "");
                            })
                        }

                        QQC2.ToolButton {
                            icon.name: "document-export"
                            QQC2.ToolTip.visible: hovered
                            QQC2.ToolTip.text: I18n.t("kde.m4.exportBackup")
                            onClicked: {
                                dialog.pendingExportFile = String(localRow.modelData.filename || "");
                                exportFileDialog.open();
                            }
                        }

                        QQC2.ToolButton {
                            icon.name: "edit-delete"
                            onClicked: Api.deleteLocalBackup(String(localRow.modelData.filename || "")).then(function () {
                                dialog.refreshLocal();
                            }, function () {})
                        }
                    }
                }
            }
        }

        // ---- Tab 1: WebDAV ----
        ColumnLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: dialog.activeTab === 1
            spacing: Kirigami.Units.smallSpacing

            Kirigami.FormLayout {
                Layout.fillWidth: true
                QQC2.TextField { id: webdavUrl; Kirigami.FormData.label: I18n.t("kde.backup.webdavUrl") + I18n.colon; Layout.fillWidth: true }
                QQC2.TextField { id: webdavUser; Kirigami.FormData.label: I18n.t("kde.backup.username") + I18n.colon; Layout.fillWidth: true }
                QQC2.TextField { id: webdavPass; Kirigami.FormData.label: I18n.t("kde.backup.password") + I18n.colon; Layout.fillWidth: true; echoMode: TextInput.Password }
            }

            RowLayout {
                Layout.fillWidth: true
                QQC2.Button {
                    text: I18n.t("kde.m4.saveWebdav")
                    icon.name: "document-save"
                    onClicked: Api.saveWebdavConfig(webdavUrl.text.trim(), webdavUser.text.trim(), webdavPass.text).then(function () {
                        Notice.success(I18n.t("kde.m4.saveWebdav"), "");
                        VergeStore.refresh();
                    }, function (err) {
                        Notice.error(I18n.t("kde.m4.saveWebdav"), (err && err.detail) ? String(err.detail) : "");
                    })
                }
                QQC2.Button {
                    text: I18n.t("kde.m4.uploadWebdav")
                    icon.name: "cloud-upload"
                    enabled: !dialog.busy
                    onClicked: {
                        dialog.busy = true;
                        Api.createWebdavBackup().then(function () {
                            dialog.busy = false;
                            Notice.success(I18n.t("kde.m4.uploadWebdav"), "");
                            dialog.refreshWebdav();
                        }, function (err) {
                            dialog.busy = false;
                            Notice.error(I18n.t("kde.m4.uploadWebdav"), (err && err.detail) ? String(err.detail) : "");
                        });
                    }
                }
                QQC2.Button {
                    text: I18n.t("kde.m4.refresh")
                    icon.name: "view-refresh"
                    enabled: !dialog.busy
                    onClicked: dialog.refreshWebdav()
                }
            }

            QQC2.ScrollView {
                Layout.fillWidth: true
                Layout.preferredHeight: 165

                ListView {
                    id: wdList
                    clip: true
                    model: dialog.webdavFiles

                    delegate: RowLayout {
                        id: wdRow
                        required property var modelData
                        width: wdList.width - 8

                        QQC2.Label {
                            Layout.fillWidth: true
                            elide: Text.ElideMiddle
                            text: String(wdRow.modelData.href || "")
                        }
                        QQC2.Button {
                            text: I18n.t("kde.m4.restore")
                            onClicked: Api.restoreWebdavBackup(String(wdRow.modelData.href || "")).then(function () {
                                Notice.success(I18n.t("kde.m4.restore"), "");
                            }, function (err) {
                                Notice.error(I18n.t("kde.m4.restore"), (err && err.detail) ? String(err.detail) : "");
                            })
                        }
                        QQC2.ToolButton {
                            icon.name: "edit-delete"
                            onClicked: Api.deleteWebdavBackup(String(wdRow.modelData.href || "")).then(function () {
                                dialog.refreshWebdav();
                            }, function () {})
                        }
                    }
                }
            }
        }

        // ---- Tab 2: Auto Backup ----
        Kirigami.FormLayout {
            Layout.fillWidth: true
            visible: dialog.activeTab === 2

            QQC2.CheckBox {
                id: autoOnChangeCheck
                Kirigami.FormData.label: I18n.t("kde.backup.trigger") + I18n.colon
                text: I18n.t("kde.backup.onChange")
                onToggled: VergeStore.patch({ "auto_backup_on_change": checked })
            }

            QQC2.CheckBox {
                id: autoScheduleCheck
                Kirigami.FormData.label: I18n.t("kde.backup.schedule") + I18n.colon
                text: I18n.t("kde.backup.scheduleEnable")
                onToggled: VergeStore.patch({ "enable_auto_backup_schedule": checked })
            }

            QQC2.SpinBox {
                id: autoIntervalSpin
                Kirigami.FormData.label: I18n.t("kde.backup.interval") + I18n.colon
                from: 1
                to: 720
                editable: true
                enabled: autoScheduleCheck.checked
                onValueModified: VergeStore.patch({ "auto_backup_interval_hours": value })
            }
        }
    }
}
