// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Mihomo's TUN settings, as Clash Verge Rev's dialog has them: the stack and
 * the DNS mode, the device, the routing switches (auto redirect among them on
 * Linux), the DNS hijack addresses, the MTU, and the addresses that are left
 * out of the routes.
 *
 * The dialog reads the section from what the core runs with, and saving
 * writes the whole section, as Clash Verge Rev's dialog does. In the saved
 * configuration it takes the old section's place, so a TUN setting that only
 * the file had is not kept.
 */
Kirigami.Dialog {
    id: dialog

    /**
     * `stack` as mihomo takes it, in Clash Verge Rev's order. The last is
     * mihomo's own stack, and the one a configuration starts with.
     */
    readonly property var stacks: ["system", "gvisor", "mixed", "mips"]
    readonly property string defaultStack: "mips"
    readonly property string defaultDevice: "Mihomo"
    /** `dns-mode` as mihomo takes it; the empty one is "auto". */
    readonly property var dnsModes: ["", "disabled", "native", "hijack"]

    /**
     * The width the wider controls ask for: hints wrap under them there,
     * without making the dialog wide.
     */
    readonly property int fieldWidth: 340

    // What was typed as addresses to leave out of the routes, split and checked.
    readonly property var excludes: JSON.parse(Backend.routeExcludeAddresses(routeExcludeArea.text))
    // Whether the section can go to the core: with Auto Route on, every
    // address left out of the routes has to be a CIDR block.
    readonly property bool valid: !autoRouteCheck.checked || excludes.invalid.length === 0

    title: I18n.t("kde.settings.tunConfig")
    preferredWidth: 580

    // Kirigami centres a dialog with its height in this binding. Qt then trims
    // a popup to the window wherever this puts it, and reports a binding loop
    // for every frame in which both changed: a dialog as tall as this one
    // came out of its fade-in growing in steps, with a loop reported for each.
    // Centred by its implicit height, it has its size from the first frame.
    y: parent ? Math.round((parent.height - implicitHeight) / 2) + Kirigami.Units.gridUnit * 2 * (1 - opacity) : 0
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel

    // The footer's button that fills the dialog with the defaults, for the self-test.
    property Item resetButton: null

    // Fills the dialog with the defaults; they are saved when OK is pressed,
    // as for anything else typed here.
    footerLeadingComponent: QQC2.Button {
        icon.name: "document-revert"
        text: I18n.t("kde.tun.resetToDefault")
        onClicked: dialog.fill(dialog.defaults())
        Component.onCompleted: dialog.resetButton = this
    }

    Component.onCompleted: {
        // OK waits until what was typed can go to the core.
        const ok = dialog.standardButton(Kirigami.Dialog.Ok);
        if (ok)
            ok.enabled = Qt.binding(function () { return dialog.valid; });
    }

    function loadAndOpen() {
        fill(ClashStore.baseConfig ? ClashStore.baseConfig.tun : null);
        open();
    }

    /** The settings a configuration starts with. */
    function defaults() {
        return {
            "stack": dialog.defaultStack,
            "device": dialog.defaultDevice,
            "autoRoute": true,
            "strictRoute": false,
            "autoDetectInterface": true,
            "dnsHijack": ["any:53"],
            "mtu": 1500
        };
    }

    // The list a setting holds, or none: `Array.isArray` does not know every
    // list that crosses from one part of the interface to another, so a list
    // is told by its length.
    function list(value) {
        return (value && typeof value === "object" && typeof value.length === "number") ? value : [];
    }

    // Puts a TUN section, as the core reports it, into the dialog's fields.
    // What the section leaves out has its default.
    function fill(tun: var) {
        const section = (tun && typeof tun === "object") ? tun : {};
        // A stack the list has not, or none, is the default one.
        const stack = String(section.stack ? section.stack : dialog.defaultStack).toLowerCase();
        const known = dialog.stacks.indexOf(stack);
        stackCombo.currentIndex = known >= 0 ? known : dialog.stacks.length - 1;
        const mode = section.dnsMode ? String(section.dnsMode) : "";
        dnsModeCombo.currentIndex = Math.max(0, dialog.dnsModes.indexOf(mode));
        deviceField.text = section.device ? String(section.device) : dialog.defaultDevice;
        autoRouteCheck.checked = section.autoRoute !== undefined ? Boolean(section.autoRoute) : true;
        // Auto Redirect needs Auto Route, so it is off where that is off.
        autoRedirectCheck.checked = autoRouteCheck.checked && Boolean(section.autoRedirect);
        strictRouteCheck.checked = Boolean(section.strictRoute);
        autoDetectCheck.checked = section.autoDetectInterface !== undefined ? Boolean(section.autoDetectInterface) : true;
        const hijack = dialog.list(section.dnsHijack);
        dnsHijackField.text = hijack.length > 0 ? hijack.join(", ") : "any:53";
        mtuSpin.value = (section.mtu && Number(section.mtu) >= mtuSpin.from) ? Number(section.mtu) : 1500;
        routeExcludeArea.text = dialog.list(section.routeExcludeAddress).join(", ");
    }

    /**
     * The TUN section the dialog stands for, in the keys the core takes. It
     * is written as a whole, so it has every setting of the dialog.
     */
    function section() {
        const hijack = dnsHijackField.text
            .split(",")
            .map(function (s) { return s.trim(); })
            .filter(function (s) { return s.length > 0; });
        const tun = {
            "stack": dialog.stacks[stackCombo.currentIndex],
            "device": deviceField.text.trim() || dialog.defaultDevice,
            "auto-route": autoRouteCheck.checked,
            "route-exclude-address": dialog.excludes.addresses,
            "auto-detect-interface": autoDetectCheck.checked,
            "dns-hijack": hijack,
            "dns-mode": dialog.dnsModes[dnsModeCombo.currentIndex],
            "strict-route": strictRouteCheck.checked,
            "mtu": mtuSpin.value
        };
        // Auto Redirect is Linux's, as in Clash Verge Rev's dialog.
        if (Qt.platform.os === "linux")
            tun["auto-redirect"] = autoRouteCheck.checked && autoRedirectCheck.checked;
        return tun;
    }

    onAccepted: {
        if (!dialog.valid)
            return;
        ClashStore.patchConfig({ "tun": dialog.section() }).then(function () {
            Notice.success(I18n.t("kde.settings.tunConfig"), "");
        }, function () {});
    }

    // Hooks of the headless self-test (`--smoke`): what the dialog shows as
    // its section and whether OK is on offer, and ways to fill it.
    function smokeState() {
        const ok = dialog.standardButton(Kirigami.Dialog.Ok);
        const button = dialog.resetButton;
        return {
            "stack": dialog.stacks[stackCombo.currentIndex],
            "stacks": dialog.stacks.join(","),
            "stackNames": stackCombo.model.join(","),
            "dnsModes": dialog.dnsModes.join(","),
            "dnsMode": dialog.dnsModes[dnsModeCombo.currentIndex],
            "section": dialog.section(),
            "valid": dialog.valid,
            "invalid": dialog.excludes.invalid.join(","),
            "excludeText": routeExcludeArea.text,
            "excludeJson": JSON.stringify(dialog.excludes),
            "okEnabled": ok ? ok.enabled : null,
            "resetOnShow": Boolean(button) && button.visible && button.width > 0 && button.height > 0,
            // The hints, each with the room it has.
            "hints": [stackHint.width, stackHint.height, modeHint.width, modeHint.height, redirectHint.width, redirectHint.height,
                routeHint.width, routeHint.height],
            "lastRowBottom": routeHint.mapToItem(dialog.contentItem, 0, routeHint.height).y,
            "contentHeight": dialog.contentItem.height,
            "left": dialog.x,
            "top": dialog.y,
            "width": dialog.width,
            "height": dialog.height,
            "open": dialog.visible
        };
    }

    function smokeFill(tun: var) {
        dialog.fill(tun);
    }

    function smokeReset() {
        dialog.fill(dialog.defaults());
    }

    Kirigami.FormLayout {
        id: form

        QQC2.ComboBox {
            id: stackCombo
            Kirigami.FormData.label: I18n.t("kde.tun.stack") + I18n.colon
            Layout.preferredWidth: dialog.fieldWidth
            Layout.fillWidth: true
            model: [
                I18n.t("kde.tun.stackSystem"),
                I18n.t("kde.tun.stackGvisor"),
                I18n.t("kde.tun.stackMixed"),
                I18n.t("kde.tun.stackMips")
            ]
        }

        // What the chosen stack is.
        QQC2.Label {
            id: stackHint
            Layout.preferredWidth: dialog.fieldWidth
            Layout.fillWidth: true
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            color: Kirigami.Theme.disabledTextColor
            wrapMode: Text.WordWrap
            text: [
                I18n.t("kde.tun.stackHintSystem"),
                I18n.t("kde.tun.stackHintGvisor"),
                I18n.t("kde.tun.stackHintMixed"),
                I18n.t("kde.tun.stackHintMips")
            ][stackCombo.currentIndex]
        }

        QQC2.ComboBox {
            id: dnsModeCombo
            Kirigami.FormData.label: I18n.t("kde.tun.dnsMode") + I18n.colon
            Layout.preferredWidth: dialog.fieldWidth
            Layout.fillWidth: true
            model: [
                I18n.t("kde.tun.dnsModeAuto"),
                I18n.t("kde.tun.dnsModeDisabled"),
                I18n.t("kde.tun.dnsModeNative"),
                I18n.t("kde.tun.dnsModeHijack")
            ]
        }

        QQC2.Label {
            id: modeHint
            Layout.preferredWidth: dialog.fieldWidth
            Layout.fillWidth: true
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            color: Kirigami.Theme.disabledTextColor
            wrapMode: Text.WordWrap
            text: I18n.t("kde.tun.dnsModeHint")
        }

        QQC2.TextField {
            id: deviceField
            Kirigami.FormData.label: I18n.t("kde.tun.device") + I18n.colon
            Layout.fillWidth: true
        }

        QQC2.CheckBox {
            id: autoRouteCheck
            Kirigami.FormData.label: I18n.t("kde.tun.routing") + I18n.colon
            text: I18n.t("kde.tun.autoRoute")
        }

        // Auto Redirect, with what it does under it.
        QQC2.CheckBox {
            id: autoRedirectCheck
            // It needs Auto Route.
            enabled: autoRouteCheck.checked
            text: I18n.t("kde.tun.autoRedirect")
        }

        QQC2.Label {
            id: redirectHint
            Layout.preferredWidth: dialog.fieldWidth
            Layout.fillWidth: true
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            color: Kirigami.Theme.disabledTextColor
            wrapMode: Text.WordWrap
            text: I18n.t("kde.tun.autoRedirectHint")
        }

        QQC2.CheckBox {
            id: strictRouteCheck
            text: I18n.t("kde.tun.strictRoute")
        }

        QQC2.CheckBox {
            id: autoDetectCheck
            text: I18n.t("kde.tun.autoDetectInterface")
        }

        QQC2.TextField {
            id: dnsHijackField
            Kirigami.FormData.label: I18n.t("kde.tun.dnsHijack") + I18n.colon
            Layout.fillWidth: true
            placeholderText: "any:53"
        }

        QQC2.SpinBox {
            id: mtuSpin
            Kirigami.FormData.label: "MTU:"
            Layout.alignment: Qt.AlignLeft
            from: 576
            to: 9000
            stepSize: 100
            editable: true
        }

        // The addresses left out of the routes, with what is wrong with them
        // when something is.
        QQC2.TextArea {
            id: routeExcludeArea
            Kirigami.FormData.label: I18n.t("kde.tun.routeExcludeAddress") + I18n.colon
            Layout.preferredWidth: dialog.fieldWidth
            Layout.fillWidth: true
            // It only tells with Auto Route, where the core sets the routes.
            enabled: autoRouteCheck.checked
            wrapMode: TextEdit.WordWrap
            placeholderText: "192.168.0.0/16, fd00::/8"
        }

        QQC2.Label {
            id: excludeError
            Layout.preferredWidth: dialog.fieldWidth
            Layout.fillWidth: true
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            color: Kirigami.Theme.negativeTextColor
            visible: autoRouteCheck.checked && dialog.excludes.invalid.length > 0
            wrapMode: Text.WordWrap
            text: I18n.t("kde.tun.routeExcludeAddressInvalid")
        }

        QQC2.Label {
            id: routeHint
            Layout.preferredWidth: dialog.fieldWidth
            Layout.fillWidth: true
            font.pointSize: Kirigami.Theme.smallFont.pointSize
            color: Kirigami.Theme.disabledTextColor
            wrapMode: Text.WordWrap
            text: I18n.t("kde.tun.routeExcludeAddressHint")
        }
    }
}
