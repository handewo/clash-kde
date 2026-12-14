// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Mihomo TUN configuration dialog (stack, device, MTU, auto-route,
 * auto-detect-interface, strict-route, DNS hijack).
 */
Kirigami.Dialog {
    id: dialog

    readonly property var stacks: ["gvisor", "mixed", "system"]

    title: I18n.t("kde.settings.tunConfig")
    preferredWidth: 480
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel

    function loadAndOpen() {
        const tun = (ClashStore.baseConfig && ClashStore.baseConfig.tun) ? ClashStore.baseConfig.tun : {};
        const stackVal = tun.stack ? String(tun.stack).toLowerCase() : "gvisor";
        stackCombo.currentIndex = Math.max(0, stacks.indexOf(stackVal));
        deviceField.text = tun.device ? String(tun.device) : "Mihomo";
        mtuSpin.value = (tun.mtu && Number(tun.mtu) >= 576) ? Number(tun.mtu) : 1500;
        autoRouteCheck.checked = tun.autoRoute !== undefined ? Boolean(tun.autoRoute) : true;
        autoDetectCheck.checked = tun.autoDetectInterface !== undefined ? Boolean(tun.autoDetectInterface) : true;
        strictRouteCheck.checked = Boolean(tun.strictRoute);
        const hijack = (tun.dnsHijack && typeof tun.dnsHijack.length === "number" && tun.dnsHijack.length > 0)
            ? tun.dnsHijack.join(", ")
            : "any:53";
        dnsHijackField.text = hijack;
        open();
    }

    onAccepted: {
        const hijackList = dnsHijackField.text
            .split(",")
            .map(function (s) { return s.trim(); })
            .filter(function (s) { return s.length > 0; });
        const payload = {
            "tun": {
                "stack": stacks[stackCombo.currentIndex] || "gvisor",
                "device": deviceField.text.trim() || "Mihomo",
                "mtu": mtuSpin.value,
                "auto-route": autoRouteCheck.checked,
                "auto-detect-interface": autoDetectCheck.checked,
                "strict-route": strictRouteCheck.checked,
                "dns-hijack": hijackList.length > 0 ? hijackList : ["any:53"]
            }
        };
        ClashStore.patchConfig(payload).then(function () {
            Notice.success(I18n.t("kde.settings.tunConfig"), "");
        }, function () {});
    }

    Kirigami.FormLayout {
        QQC2.ComboBox {
            id: stackCombo
            Kirigami.FormData.label: I18n.t("kde.tun.stack") + I18n.colon
            model: dialog.stacks
        }

        QQC2.TextField {
            id: deviceField
            Kirigami.FormData.label: I18n.t("kde.tun.device") + I18n.colon
            Layout.fillWidth: true
        }

        QQC2.SpinBox {
            id: mtuSpin
            Kirigami.FormData.label: "MTU:"
            from: 576
            to: 9000
            stepSize: 100
            editable: true
        }

        QQC2.TextField {
            id: dnsHijackField
            Kirigami.FormData.label: I18n.t("kde.tun.dnsHijack") + I18n.colon
            Layout.fillWidth: true
            placeholderText: "any:53"
        }

        QQC2.CheckBox {
            id: autoRouteCheck
            Kirigami.FormData.label: I18n.t("kde.tun.routing") + I18n.colon
            text: I18n.t("kde.tun.autoRoute")
        }

        QQC2.CheckBox {
            id: autoDetectCheck
            text: I18n.t("kde.tun.autoDetectInterface")
        }

        QQC2.CheckBox {
            id: strictRouteCheck
            text: I18n.t("kde.tun.strictRoute")
        }
    }
}
