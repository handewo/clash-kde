// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * The core that runs the proxy, mihomo: which channel is in use (Release or
 * Alpha), and an upgrade to the newest of it in the footer beside the Close.
 * The dialog says where an upgrade takes the core from. An upgrade first asks
 * the release; only when it has a newer core does the folder of the installed
 * core open in the system's file browser, where the file is about to change,
 * and the upgrade starts after that. The GeoData has a dialog of its own.
 */
Kirigami.Dialog {
    id: dialog

    property bool busy: false
    property string statusMsg: ""
    property bool statusError: false

    /**
     * Opens the folder of the installed core in the system's file browser, where
     * the file is about to change. A property, so that the self-test can stand
     * in for it: no browser is opened in a run.
     */
    property var openFolder: function () {
        // A folder that cannot be shown is not the upgrade's failure.
        Api.openCoreDir().catch(function () {});
    }

    /** The upgrade itself; a property for the self-test to stand in for, as `openFolder` is. */
    property var startUpgrade: function () {
        dialog.runUpgrade();
    }

    /** The core's releases on GitHub, from where an upgrade takes a new core. */
    readonly property string releaseUrl: Backend.coreReleaseUrl()

    title: I18n.t("kde.settings.coreConfig")
    preferredWidth: 480
    padding: Kirigami.Units.largeSpacing

    // No standard button: the footer is the dialog's own, as the import
    // dialog's is (CvrImportDialog), for a standard button comes before the
    // dialog's own action in the row on this desktop, and the Close is to be
    // the last.
    standardButtons: Kirigami.Dialog.NoButton
    customFooterActions: [
        Kirigami.Action {
            id: upgradeAction
            text: I18n.t("kde.core.upgrade")
            icon.name: "system-software-update"
            enabled: !dialog.busy
            onTriggered: dialog.upgrade()
        },
        Kirigami.Action {
            id: closeAction
            text: I18n.t("kde.profiles.close")
            onTriggered: dialog.close()
        }
    ]

    /** The address as a link that shows itself. */
    function linkedUrl(url: string): string {
        return "<a href=\"" + url + "\">" + url + "</a>";
    }

    /**
     * The footer as the dialog shows it, for the headless self-test (`--smoke`):
     * its own buttons and the Close, each with its place in the coordinates
     * of the footer, which lies as wide as the dialog (the dialog grows wider
     * than its content where the footer needs the room).
     */
    function smokeFooter() {
        const placed = function (button) {
            if (!button || !button.visible)
                return null;
            const at = button.mapToItem(dialog.footer, 0, 0);
            return { "text": button.text, "x": at.x, "y": at.y, "width": button.width, "height": button.height,
                "enabled": button.enabled };
        };
        return {
            "width": dialog.footer.width,
            "own": [placed(dialog.customFooterButton(upgradeAction))],
            "close": placed(dialog.customFooterButton(closeAction))
        };
    }

    function loadAndOpen() {
        statusMsg = "";
        statusError = false;
        open();
    }

    function switchCore(coreName: string) {
        if (busy || VergeStore.clashCore === coreName)
            return;
        busy = true;
        statusMsg = "";
        Api.changeClashCore(coreName).then(function (failure) {
            busy = false;
            if (failure && failure.detail) {
                statusError = true;
                statusMsg = String(failure.detail);
            } else {
                statusError = false;
                statusMsg = I18n.t("kde.core.switchedTo", { "name": coreName });
                VergeStore.refresh();
                ClashStore.refresh();
            }
        }, function (err) {
            busy = false;
            statusError = true;
            statusMsg = (err && err.detail) ? String(err.detail) : "";
        });
    }

    /** "Upgrade core": the release is asked first whether it has a newer core. */
    function upgrade() {
        if (busy)
            return;
        busy = true;
        statusMsg = "";
        Api.checkCoreUpgrade().then(function (check) {
            dialog.afterCheck(check);
        }, function (err) {
            busy = false;
            statusError = true;
            statusMsg = (err && err.detail) ? String(err.detail) : "";
        });
    }

    /**
     * The release has answered. A core that is up to date is said to be so.
     * Otherwise the folder of the installed core opens in the system's file
     * browser, where the file is about to change, and the upgrade starts after
     * that.
     */
    function afterCheck(check) {
        busy = false;
        if (!check || check.upToDate) {
            statusError = false;
            statusMsg = I18n.t("kde.core.upToDate");
            ClashStore.refresh();
            return;
        }
        dialog.openFolder();
        dialog.startUpgrade();
    }

    /** Downloads the newest core, puts it in place and restarts the core. */
    function runUpgrade() {
        busy = true;
        statusMsg = "";
        Api.upgradeClashCore(true).then(function (report) {
            busy = false;
            statusError = false;
            statusMsg = report && report.upgraded ? I18n.t("kde.core.upgraded") : I18n.t("kde.core.upToDate");
            ClashStore.refresh();
        }, function (err) {
            busy = false;
            statusError = true;
            // Where the folder of the core is the administrator's, the desktop asks for the
            // password; when it is not given the core stays as it is.
            statusMsg = (err && err.code === "CORE_UPGRADE_PASSWORD_NOT_GIVEN")
                ? I18n.t("kde.core.passwordNotGiven")
                : ((err && err.detail) ? String(err.detail) : "");
        });
    }

    // ---- Hooks of the headless self-test (`--smoke`) ----

    /**
     * What the dialog says: where it lies in the window, where it says a new
     * core comes from (link included) and whether that note is on show, and
     * the buttons of its own it offers, with their icons, the upgrade among
     * them from the footer.
     */
    function smokeState(): var {
        const buttons = [releaseButton, alphaButton].concat(dialog.customFooterButton(upgradeAction) || []);
        return {
            "open": visible,
            "title": title,
            "url": releaseUrl,
            "source": sourceMessage.text,
            "noteShown": sourceMessage.visible && sourceMessage.opacity > 0.99
                && sourceMessage.width > 0 && sourceMessage.height > 0,
            "noteBottom": sourceMessage.mapToItem(dialog.contentItem, 0, sourceMessage.height).y,
            "contentHeight": dialog.contentItem.height,
            "footer": dialog.smokeFooter(),
            "buttons": buttons.map(function (button) { return button.text + "|" + button.icon.name; }),
            "left": dialog.x,
            "top": dialog.y,
            "width": dialog.width,
            "height": dialog.height
        };
    }

    ColumnLayout {
        spacing: Kirigami.Units.mediumSpacing

        Kirigami.InlineMessage {
            id: sourceMessage

            Layout.fillWidth: true
            visible: true
            type: Kirigami.MessageType.Information
            text: I18n.t("kde.core.about", { "release": dialog.linkedUrl(dialog.releaseUrl) })
            onLinkActivated: function (link) {
                Qt.openUrlExternally(link);
            }
        }

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: dialog.statusMsg.length > 0
            type: dialog.statusError ? Kirigami.MessageType.Error : Kirigami.MessageType.Positive
            text: dialog.statusMsg
        }

        Kirigami.FormLayout {
            Layout.fillWidth: true

            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.settings.coreVersion") + I18n.colon
                font.bold: true
                text: VergeStore.clashCore + (ClashStore.version ? (" (" + ClashStore.version + ")") : "")
            }

            RowLayout {
                Kirigami.FormData.label: I18n.t("kde.core.channel") + I18n.colon
                spacing: Kirigami.Units.smallSpacing

                QQC2.Button {
                    id: releaseButton
                    text: I18n.t("kde.core.release")
                    checked: VergeStore.clashCore === "verge-mihomo"
                    enabled: !dialog.busy
                    onClicked: dialog.switchCore("verge-mihomo")
                }

                QQC2.Button {
                    id: alphaButton
                    text: I18n.t("kde.core.alpha")
                    checked: VergeStore.clashCore === "verge-mihomo-alpha"
                    enabled: !dialog.busy
                    onClicked: dialog.switchCore("verge-mihomo-alpha")
                }
            }

        }
    }
}
