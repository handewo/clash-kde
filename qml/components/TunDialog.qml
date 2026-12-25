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
 * out of the routes. All but the MTU have a line under them saying what they
 * do.
 *
 * The rows lie in two columns where the window is wide enough for both, the
 * device and its DNS at the left and the routing at the right: with a line
 * under every row, one column is taller than a window of the usual size. In a
 * narrower window the columns come one under the other, in the same order.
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
     * The width the wider controls of the device ask for: hints wrap under
     * them there, without making the dialog wide.
     */
    readonly property int fieldWidth: 300
    /** The width the routing's column asks for, in which its lines wrap. */
    readonly property int routingWidth: 340

    /**
     * Two columns when the window is wider than both together by a margin at
     * each side; see the top of the file.
     */
    readonly property bool sideBySide: Boolean(parent)
        && parent.width >= dialog.twoColumnWidth + Kirigami.Units.largeSpacing * 8
    /** What both columns take together, the dialog's padding aside. */
    readonly property real twoColumnWidth: deviceForm.implicitWidth + columns.columnSpacing + routingForm.implicitWidth

    // What was typed as addresses to leave out of the routes, split and checked.
    readonly property var excludes: JSON.parse(Backend.routeExcludeAddresses(routeExcludeArea.text))
    // Whether the section can go to the core: with Auto Route on, every
    // address left out of the routes has to be a CIDR block.
    readonly property bool valid: !autoRouteCheck.checked || excludes.invalid.length === 0

    title: I18n.t("kde.settings.tunConfig")
    preferredWidth: dialog.sideBySide ? dialog.twoColumnWidth : 580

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

    // A line under a control, saying what it does. It is set as KDE's own
    // description under an option is, in the usual size and the disabled
    // colour: the small size was too small to read. It wraps in the width its
    // row leaves, which each says with `Layout.preferredWidth`.
    component Hint: QQC2.Label {
        Layout.fillWidth: true
        color: Kirigami.Theme.disabledTextColor
        wrapMode: Text.WordWrap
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
        deviceField.text = section.device ? String(section.device) : dialog.defaultDevice;
        autoRouteCheck.checked = section.autoRoute !== undefined ? Boolean(section.autoRoute) : true;
        // Auto Redirect needs Auto Route, so it is off where that is off.
        autoRedirectCheck.checked = autoRouteCheck.checked && Boolean(section.autoRedirect);
        // Hijack without Auto Redirect does what Native does, so that is how it is shown.
        const mode = section.dnsMode ? String(section.dnsMode) : "";
        dnsModeCombo.currentIndex = Math.max(0, dialog.dnsModes.indexOf(
            (mode === "hijack" && !autoRedirectCheck.checked) ? "native" : mode));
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
            // Auto Redirect needs Auto Route.
            "auto-redirect": autoRouteCheck.checked && autoRedirectCheck.checked,
            "strict-route": strictRouteCheck.checked,
            "mtu": mtuSpin.value
        };
        return tun;
    }

    function dnsMode() {
        return dialog.dnsModes[dnsModeCombo.currentIndex];
    }

    /**
     * The DNS mode chosen from the list. Hijack forces every DNS query to
     * mihomo with firewall rules, which are part of Auto Redirect, and that
     * needs Auto Route: choosing it turns both on.
     */
    function chooseDnsMode(index) {
        dnsModeCombo.currentIndex = Math.max(0, index);
        if (dialog.dnsMode() === "hijack") {
            autoRouteCheck.checked = true;
            autoRedirectCheck.checked = true;
        }
    }

    // Auto Route switched by hand. Off, Auto Redirect goes off with it.
    function autoRouteSwitched(on) {
        if (!on) {
            autoRedirectCheck.checked = false;
            leaveHijack();
        }
    }

    // Auto Redirect switched by hand. Off, Hijack is Native.
    function autoRedirectSwitched(on) {
        if (!on)
            leaveHijack();
    }

    // Hijack without Auto Redirect does what Native does: it is shown as that.
    function leaveHijack() {
        if (dialog.dnsMode() === "hijack")
            dnsModeCombo.currentIndex = dialog.dnsModes.indexOf("native");
    }

    onAccepted: {
        if (!dialog.valid)
            return;
        ClashStore.patchConfig({ "tun": dialog.section() }).then(function () {
            Notice.success(I18n.t("kde.settings.tunConfig"), "");
        }, function () {});
    }

    // Where an item of the dialog's content lies: x, y, width and height.
    function place(item) {
        const point = item.mapToItem(dialog.contentItem, 0, 0);
        return [point.x, point.y, item.width, item.height];
    }

    // Hooks of the headless self-test (`--smoke`): what the dialog shows as
    // its section and whether OK is on offer, and ways to fill it.
    function smokeState() {
        const ok = dialog.standardButton(Kirigami.Dialog.Ok);
        const button = dialog.resetButton;
        const device = dialog.place(deviceForm);
        const routing = dialog.place(routingForm);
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
            // The line under the DNS mode, and whether it has the room its text needs.
            "modeHint": modeHint.text,
            "modeHintRoom": [modeHint.width, modeHint.height, modeHint.implicitHeight],
            // The lines under the controls, each with the room it has, in the
            // order of the rows: stack, DNS mode, device, DNS hijack, Auto
            // route, Auto redirect, Strict route, Auto-detect interface, and
            // the addresses left out of the routes.
            "hints": [stackHint.width, stackHint.height, modeHint.width, modeHint.height, deviceHint.width, deviceHint.height,
                hijackHint.width, hijackHint.height, autoRouteHint.width, autoRouteHint.height, redirectHint.width, redirectHint.height,
                strictHint.width, strictHint.height, detectHint.width, detectHint.height, routeHint.width, routeHint.height],
            // The lines each of them is wrapped into.
            "hintLines": [stackHint.lineCount, modeHint.lineCount, deviceHint.lineCount, hijackHint.lineCount,
                autoRouteHint.lineCount, redirectHint.lineCount, strictHint.lineCount, detectHint.lineCount, routeHint.lineCount],
            // The pixel size of the help lines' font, of a field's, and of the theme's small one.
            "fontSizes": [modeHint.font.pixelSize, deviceField.font.pixelSize, Kirigami.Theme.smallFont.pixelSize],
            // Whether the rows lie in two columns, and where each lies in the content.
            "columns": dialog.sideBySide ? 2 : 1,
            "columnGeometry": [device, routing],
            "contentWidth": dialog.contentItem.width,
            "lastRowBottom": Math.max(device[1] + device[3], routing[1] + routing[3]),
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

    function smokeChooseDnsMode(mode: string) {
        dialog.chooseDnsMode(dialog.dnsModes.indexOf(mode));
    }

    function smokeSwitchAutoRoute(on: bool) {
        autoRouteCheck.checked = on;
        dialog.autoRouteSwitched(on);
    }

    function smokeSwitchAutoRedirect(on: bool) {
        autoRedirectCheck.checked = on;
        dialog.autoRedirectSwitched(on);
    }

    // The device and its DNS at the left, the routing at the right, each
    // column aligned with the top of the other.
    GridLayout {
        id: columns

        columns: dialog.sideBySide ? 2 : 1
        columnSpacing: Kirigami.Units.largeSpacing * 4
        rowSpacing: Kirigami.Units.largeSpacing * 2

        Kirigami.FormLayout {
            id: deviceForm

            Layout.alignment: Qt.AlignTop
            Layout.fillWidth: true
            // The labels stay beside their fields: in a window narrower than
            // the two columns the dialog has the width it always had.
            wideMode: true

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
            Hint {
                id: stackHint
                Layout.preferredWidth: dialog.fieldWidth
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
                onActivated: function (index) { dialog.chooseDnsMode(index); }
            }

            // What the chosen mode does, as the stack's line says what the chosen
            // stack is.
            Hint {
                id: modeHint
                Layout.preferredWidth: dialog.fieldWidth
                text: [
                    I18n.t("kde.tun.dnsModeHintAuto"),
                    I18n.t("kde.tun.dnsModeHintDisabled"),
                    I18n.t("kde.tun.dnsModeHintNative"),
                    I18n.t("kde.tun.dnsModeHintHijack")
                ][dnsModeCombo.currentIndex]
            }

            QQC2.TextField {
                id: deviceField
                Kirigami.FormData.label: I18n.t("kde.tun.device") + I18n.colon
                Layout.fillWidth: true
            }

            Hint {
                id: deviceHint
                Layout.preferredWidth: dialog.fieldWidth
                text: I18n.t("kde.tun.deviceHint")
            }

            QQC2.TextField {
                id: dnsHijackField
                Kirigami.FormData.label: I18n.t("kde.tun.dnsHijack") + I18n.colon
                Layout.fillWidth: true
                placeholderText: "any:53"
            }

            Hint {
                id: hijackHint
                Layout.preferredWidth: dialog.fieldWidth
                text: I18n.t("kde.tun.dnsHijackHint")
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
        }

        Kirigami.FormLayout {
            id: routingForm

            Layout.alignment: Qt.AlignTop
            Layout.fillWidth: true
            wideMode: true

            // The routing switches, each with what it does under it. The title
            // starts where the switches start: the form's own section titles
            // are centred over the form, which beside a column of labels and
            // fields reads as adrift.
            Kirigami.Heading {
                level: 3
                type: Kirigami.Heading.Type.Primary
                text: I18n.t("kde.tun.routing")
            }

            QQC2.CheckBox {
                id: autoRouteCheck
                text: I18n.t("kde.tun.autoRoute")
                onToggled: dialog.autoRouteSwitched(checked)
            }

            Hint {
                id: autoRouteHint
                Layout.preferredWidth: dialog.routingWidth
                text: I18n.t("kde.tun.autoRouteHint")
            }

            // Auto Redirect, with what it does under it.
            QQC2.CheckBox {
                id: autoRedirectCheck
                // It needs Auto Route.
                enabled: autoRouteCheck.checked
                text: I18n.t("kde.tun.autoRedirect")
                onToggled: dialog.autoRedirectSwitched(checked)
            }

            Hint {
                id: redirectHint
                Layout.preferredWidth: dialog.routingWidth
                text: I18n.t("kde.tun.autoRedirectHint")
            }

            QQC2.CheckBox {
                id: strictRouteCheck
                text: I18n.t("kde.tun.strictRoute")
            }

            Hint {
                id: strictHint
                Layout.preferredWidth: dialog.routingWidth
                text: I18n.t("kde.tun.strictRouteHint")
            }

            QQC2.CheckBox {
                id: autoDetectCheck
                text: I18n.t("kde.tun.autoDetectInterface")
            }

            Hint {
                id: detectHint
                Layout.preferredWidth: dialog.routingWidth
                text: I18n.t("kde.tun.autoDetectInterfaceHint")
            }

            // The addresses left out of the routes, with what is wrong with them
            // when something is.
            Kirigami.Heading {
                level: 3
                type: Kirigami.Heading.Type.Primary
                topPadding: Kirigami.Units.largeSpacing * 2
                text: I18n.t("kde.tun.routeExcludeAddress")
            }

            QQC2.TextArea {
                id: routeExcludeArea
                Layout.preferredWidth: dialog.routingWidth
                Layout.fillWidth: true
                // It only tells with Auto Route, where the core sets the routes.
                enabled: autoRouteCheck.checked
                wrapMode: TextEdit.WordWrap
                placeholderText: "192.168.0.0/16, fd00::/8"
            }

            Hint {
                id: excludeError
                Layout.preferredWidth: dialog.routingWidth
                color: Kirigami.Theme.negativeTextColor
                visible: autoRouteCheck.checked && dialog.excludes.invalid.length > 0
                text: I18n.t("kde.tun.routeExcludeAddressInvalid")
            }

            Hint {
                id: routeHint
                Layout.preferredWidth: dialog.routingWidth
                text: I18n.t("kde.tun.routeExcludeAddressHint")
            }
        }
    }
}
