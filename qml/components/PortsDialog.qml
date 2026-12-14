// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Full proxy port settings dialog (Mixed, SOCKS5, HTTP, Redir, TProxy) with
 * live `probe_listener` availability checks and atomic `save_proxy_ports`.
 */
Kirigami.Dialog {
    id: dialog

    property string probeStatus: ""
    property bool probeError: false

    title: I18n.t("kde.settings.portsConfig")
    preferredWidth: 500
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel

    function loadAndOpen() {
        const cfg = VergeStore.config || {};
        mixedSpin.value = ClashStore.mixedPort > 0 ? ClashStore.mixedPort : Number(cfg.verge_mixed_port || 7897);
        socksCheck.checked = Boolean(cfg.verge_socks_enabled);
        socksSpin.value = Number(cfg.verge_socks_port || 7898);
        httpCheck.checked = Boolean(cfg.verge_http_enabled);
        httpSpin.value = Number(cfg.verge_port || 7899);
        redirCheck.checked = Boolean(cfg.verge_redir_enabled);
        redirSpin.value = Number(cfg.verge_redir_port || 7895);
        tproxyCheck.checked = Boolean(cfg.verge_tproxy_enabled);
        tproxySpin.value = Number(cfg.verge_tproxy_port || 7896);
        probeStatus = "";
        probeError = false;
        open();
    }

    function probe(label: string, port: int, transports: var) {
        probeStatus = label + I18n.colon + port + " …";
        probeError = false;
        Api.probeListener({
            "label": label,
            "host": "127.0.0.1",
            "port": port,
            "transports": transports
        }).then(function () {
            probeError = false;
            probeStatus = label + I18n.colon + port + " — " + I18n.t("kde.m4.portFree");
        }, function (err) {
            probeError = true;
            probeStatus = label + I18n.colon + port + " — " + ((err && err.detail) ? String(err.detail) : I18n.t("kde.m4.portBusy"));
        });
    }

    onAccepted: {
        Api.saveProxyPorts({
            "mixedPort": mixedSpin.value,
            "socks": { "enabled": socksCheck.checked, "port": socksSpin.value },
            "http": { "enabled": httpCheck.checked, "port": httpSpin.value },
            "redir": { "enabled": redirCheck.checked, "port": redirSpin.value },
            "tproxy": { "enabled": tproxyCheck.checked, "port": tproxySpin.value }
        }).then(function () {
            Notice.success(I18n.t("kde.settings.applyPorts"), "");
            VergeStore.refresh();
            ClashStore.refresh();
        }, function (err) {
            Notice.error(I18n.t("kde.settings.applyPorts"), (err && err.detail) ? String(err.detail) : "");
        });
    }

    ColumnLayout {
        spacing: Kirigami.Units.smallSpacing

        Kirigami.InlineMessage {
            Layout.fillWidth: true
            visible: dialog.probeStatus.length > 0
            type: dialog.probeError ? Kirigami.MessageType.Error : Kirigami.MessageType.Positive
            text: dialog.probeStatus
        }

        Kirigami.FormLayout {
            Layout.fillWidth: true

            RowLayout {
                Kirigami.FormData.label: I18n.t("kde.settings.mixedPort") + I18n.colon
                QQC2.SpinBox { id: mixedSpin; from: 1024; to: 65535; editable: true }
                QQC2.Button {
                    text: I18n.t("kde.m4.probe")
                    onClicked: dialog.probe("mixed", mixedSpin.value, ["tcp", "udp"])
                }
            }

            RowLayout {
                Kirigami.FormData.label: I18n.t("kde.settings.socksPort") + I18n.colon
                QQC2.CheckBox { id: socksCheck }
                QQC2.SpinBox { id: socksSpin; from: 1024; to: 65535; editable: true; enabled: socksCheck.checked }
                QQC2.Button {
                    text: I18n.t("kde.m4.probe")
                    onClicked: dialog.probe("socks", socksSpin.value, ["tcp", "udp"])
                }
            }

            RowLayout {
                Kirigami.FormData.label: I18n.t("kde.settings.httpPort") + I18n.colon
                QQC2.CheckBox { id: httpCheck }
                QQC2.SpinBox { id: httpSpin; from: 1024; to: 65535; editable: true; enabled: httpCheck.checked }
                QQC2.Button {
                    text: I18n.t("kde.m4.probe")
                    onClicked: dialog.probe("http", httpSpin.value, ["tcp"])
                }
            }

            RowLayout {
                Kirigami.FormData.label: I18n.t("kde.settings.redirPort") + I18n.colon
                QQC2.CheckBox { id: redirCheck }
                QQC2.SpinBox { id: redirSpin; from: 1024; to: 65535; editable: true; enabled: redirCheck.checked }
                QQC2.Button {
                    text: I18n.t("kde.m4.probe")
                    onClicked: dialog.probe("redir", redirSpin.value, ["tcp"])
                }
            }

            RowLayout {
                Kirigami.FormData.label: I18n.t("kde.settings.tproxyPort") + I18n.colon
                QQC2.CheckBox { id: tproxyCheck }
                QQC2.SpinBox { id: tproxySpin; from: 1024; to: 65535; editable: true; enabled: tproxyCheck.checked }
                QQC2.Button {
                    text: I18n.t("kde.m4.probe")
                    onClicked: dialog.probe("tproxy", tproxySpin.value, ["tcp", "udp"])
                }
            }
        }
    }
}
