// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Privileged service (`clash-verge-service`) lifecycle dialog: install,
 * reinstall, force repair or uninstall, offered in the footer beside the
 * Close. It also says what the service is and where clash-kde got it, since
 * it is not this application's.
 */
Kirigami.Dialog {
    id: dialog

    property string triggerReason: ""
    property bool busy: false
    property string errorText: ""

    /** The release page of the service, from where the build took it. */
    readonly property string releaseUrl: Backend.serviceReleaseUrl()

    title: I18n.t("kde.settings.serviceMode")
    preferredWidth: 500
    padding: Kirigami.Units.largeSpacing

    // No standard button: the footer is the dialog's own, as the import
    // dialog's is (CvrImportDialog), for a standard button comes before the
    // dialog's own actions in the row on this desktop, and the Close is to
    // be the last. The four actions have no icon: with icons the row was as
    // wide as the smallest window in the longest languages.
    standardButtons: Kirigami.Dialog.NoButton
    customFooterActions: [
        Kirigami.Action {
            id: installAction
            text: I18n.t("kde.m4.serviceInstall")
            enabled: !dialog.busy && RunState.service === "notInstalled"
            onTriggered: dialog._run(Api.installService(), text)
        },
        Kirigami.Action {
            id: reinstallAction
            text: I18n.t("kde.m4.serviceReinstall")
            enabled: !dialog.busy && RunState.service !== "notInstalled"
            onTriggered: dialog._run(Api.reinstallService(), text)
        },
        Kirigami.Action {
            id: repairAction
            text: I18n.t("kde.m4.serviceRepair")
            enabled: !dialog.busy
            onTriggered: dialog._run(Api.repairService(), text)
        },
        Kirigami.Action {
            id: uninstallAction
            text: I18n.t("kde.m4.serviceUninstall")
            enabled: !dialog.busy && RunState.service !== "notInstalled"
            onTriggered: dialog._run(Api.uninstallService(), text)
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

    // Hook of the headless self-test (`--smoke`): what the dialog says about where the service comes from,
    // and where it lies in the window.
    function smokeSource() {
        return {
            "open": dialog.visible,
            "url": dialog.releaseUrl,
            // What the note says, link included.
            "source": sourceMessage.text,
            // Whether the note is on show: shown, not still faded out, and with room.
            "noteShown": sourceMessage.visible && sourceMessage.opacity > 0.99
                && sourceMessage.width > 0 && sourceMessage.height > 0,
            // Where the note ends, counted from the top of what the dialog shows.
            "noteBottom": sourceMessage.mapToItem(dialog.contentItem, 0, sourceMessage.height).y,
            "contentHeight": dialog.contentItem.height,
            "footer": dialog.smokeFooter(),
            "left": dialog.x,
            "top": dialog.y,
            "width": dialog.width,
            "height": dialog.height
        };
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
            "own": [installAction, reinstallAction, repairAction, uninstallAction].map(function (action) {
                return placed(dialog.customFooterButton(action));
            }),
            "close": placed(dialog.customFooterButton(closeAction))
        };
    }

    function openWithReason(reason: string) {
        triggerReason = reason || "";
        errorText = "";
        RunState.refresh();
        open();
    }

    function _run(promise: var, okTitle: string) {
        busy = true;
        errorText = "";
        promise.then(function () {
            busy = false;
            RunState.refresh();
            Notice.success(okTitle, "");
        }, function (err) {
            busy = false;
            errorText = (err && err.detail) ? String(err.detail) : String(err || "");
            RunState.refresh();
        });
    }

    ColumnLayout {
        spacing: Kirigami.Units.mediumSpacing

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: dialog.errorText.length > 0
            type: Kirigami.MessageType.Error
            text: dialog.errorText
        }

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: RunState.serviceUnavailableReason.length > 0
            type: Kirigami.MessageType.Warning
            text: RunState.serviceUnavailableReason
        }

        // The service is not this application's: it is Clash Verge Rev's.
        // The note says so and where it came from.
        // (A Kirigami banner is hidden until it is told to show.)
        Kirigami.InlineMessage {
            id: sourceMessage

            Layout.fillWidth: true
            visible: true
            type: Kirigami.MessageType.Information
            text: I18n.t("kde.service.about", { "release": dialog.linkedUrl(dialog.releaseUrl) })
            onLinkActivated: function (link) {
                Qt.openUrlExternally(link);
            }
        }

        Kirigami.FormLayout {
            Layout.fillWidth: true

            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.settings.privilegedService") + I18n.colon
                font.bold: true
                text: I18n.serviceState(RunState.service)
            }

            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.settings.runningMode") + I18n.colon
                text: I18n.runMode(RunState.mode)
            }

            QQC2.Label {
                Kirigami.FormData.label: I18n.t("kde.toolbar.tun") + I18n.colon
                text: RunState.tunCapable ? I18n.t("kde.service.tunReady") : I18n.t("kde.service.tunNeedsService")
            }
        }

    }
}
