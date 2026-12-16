// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick

import org.kde.kirigamiaddons.formcard as FormCard

import io.github.handewo.clash_kde

/**
 * Settings page built on Kirigami Addons `FormCard`:
 * - System (system proxy, TUN, privileged service, autostart, silent start)
 * - Clash Core (allow LAN, IPv6, unified delay, process names, log level, ports, DNS, core, controller/CORS/WebUI, interfaces, tunnels)
 * - Application (language, theme mode, start page, lite mode, hotkeys, tray, backup/WebDAV, tools, CVR import, copy env)
 * - Status & About (core version, running mode, listen address, uptime, rule count, restart core, folders, diagnostics, quit)
 */
FormCard.FormCardPage {
    id: page

    title: I18n.t("kde.nav.settings")

    property string uptimeText: "—"

    readonly property var logLevels: ["debug", "info", "warning", "error", "silent"]
    readonly property var languageCodes: ["en", "zh"]
    readonly property var themeModes: ["system", "light", "dark"]
    readonly property var startPages: ["proxies", "profiles", "connections", "rules", "logs", "unlock", "settings"]

    // Hooks of the headless self-test (`--smoke`): it captures the TUN settings.
    function smokeOpenDialog() {
        tunDialog.loadAndOpen();
    }

    function smokeCloseDialog() {
        tunDialog.close();
    }

    function smokeIsDialogOpen(): bool {
        return tunDialog.visible;
    }

    function refreshUptime() {
        Api.getAppUptime().then(function (ms) {
            const totalSecs = Math.floor(Number(ms || 0) / 1000);
            const h = Math.floor(totalSecs / 3600);
            const m = Math.floor((totalSecs % 3600) / 60);
            const s = totalSecs % 60;
            if (h > 0)
                uptimeText = I18n.t("kde.unit.hour", { "n": h }) + " " + I18n.t("kde.unit.minute", { "n": m }) + " " + I18n.t("kde.unit.second", { "n": s });
            else if (m > 0)
                uptimeText = I18n.t("kde.unit.minute", { "n": m }) + " " + I18n.t("kde.unit.second", { "n": s });
            else
                uptimeText = I18n.t("kde.unit.second", { "n": s });
        }).catch(function () {});
    }

    Component.onCompleted: refreshUptime()

    Timer {
        interval: 5000
        repeat: true
        running: page.visible
        onTriggered: page.refreshUptime()
    }

    // ---- System ----
    FormCard.FormHeader {
        title: I18n.t("kde.settings.systemSection")
    }

    FormCard.FormCard {
        FormCard.FormSwitchDelegate {
            text: I18n.t("kde.settings.systemProxy")
            description: I18n.t("kde.settings.systemProxyDesc")
            checked: VergeStore.systemProxyEnabled
            enabled: Backend.ready && !VergeStore.busy
            onToggled: VergeStore.setSystemProxy(checked)
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.sysProxyConfig")
            description: I18n.t("kde.settings.sysProxyConfigDesc")
            icon.name: "globe-symbolic"
            onClicked: sysProxyDialog.loadAndOpen()
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormSwitchDelegate {
            text: I18n.t("kde.settings.tunMode")
            description: RunState.tunCapable
                ? I18n.t("kde.settings.tunConfigDesc")
                : I18n.t("kde.toolbar.tunUnavailable")
            checked: VergeStore.tunEnabled
            enabled: Backend.ready && !VergeStore.busy
            onToggled: VergeStore.setTunMode(checked)
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.tunConfig")
            description: I18n.t("kde.settings.tunConfigDesc")
            icon.name: "network-rj11-female"
            onClicked: tunDialog.loadAndOpen()
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.serviceMode")
            description: I18n.t("kde.settings.serviceModeDesc") + " " + I18n.t("kde.settings.stateTag", { "state": I18n.serviceState(RunState.service) })
            icon.name: "system-run"
            onClicked: Notice.requestService("settings")
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormSwitchDelegate {
            text: I18n.t("kde.settings.autoLaunch")
            description: I18n.t("kde.settings.autoLaunchDesc")
            checked: Boolean(VergeStore.config && VergeStore.config.enable_auto_launch)
            enabled: Backend.ready && !VergeStore.busy
            onToggled: VergeStore.patch({ "enable_auto_launch": checked })
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormSwitchDelegate {
            text: I18n.t("kde.settings.silentStart")
            description: I18n.t("kde.settings.silentStartDesc")
            checked: Boolean(VergeStore.config && VergeStore.config.enable_silent_start)
            enabled: Backend.ready && !VergeStore.busy
            onToggled: VergeStore.patch({ "enable_silent_start": checked })
        }
    }

    // ---- Clash Core ----
    FormCard.FormHeader {
        title: I18n.t("kde.settings.clashSection")
    }

    FormCard.FormCard {
        FormCard.FormSwitchDelegate {
            text: I18n.t("kde.settings.allowLan")
            description: I18n.t("kde.settings.allowLanDesc")
            checked: ClashStore.allowLan
            enabled: Backend.ready && !ClashStore.busy
            onToggled: ClashStore.patchConfig({ "allow-lan": checked }).catch(function () {})
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormSwitchDelegate {
            text: I18n.t("kde.settings.ipv6")
            description: I18n.t("kde.settings.ipv6Desc")
            checked: ClashStore.ipv6
            enabled: Backend.ready && !ClashStore.busy
            onToggled: ClashStore.patchConfig({ "ipv6": checked }).catch(function () {})
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormSwitchDelegate {
            text: I18n.t("kde.settings.unifiedDelay")
            description: I18n.t("kde.settings.unifiedDelayDesc")
            checked: ClashStore.unifiedDelay
            enabled: Backend.ready && !ClashStore.busy
            onToggled: ClashStore.patchConfig({ "unified-delay": checked }).catch(function () {})
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormSwitchDelegate {
            text: I18n.t("kde.settings.processNames")
            description: I18n.t("kde.settings.processNamesDesc")
            checked: ClashStore.findProcessMode === "always"
            enabled: Backend.ready && !ClashStore.busy && ClashStore.findProcessMode.length > 0
            onToggled: ClashStore.patchConfig({ "find-process-mode": checked ? "always" : "strict" }).catch(function () {})
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormComboBoxDelegate {
            text: I18n.t("kde.settings.logLevel")
            model: page.logLevels
            currentIndex: Math.max(0, page.logLevels.indexOf(ClashStore.logLevel))
            enabled: Backend.ready && !ClashStore.busy
            onActivated: function (idx) {
                if (idx >= 0 && idx < page.logLevels.length)
                    ClashStore.patchConfig({ "log-level": page.logLevels[idx] }).catch(function () {});
            }
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.portsConfig")
            description: I18n.t("kde.settings.portsConfigDesc") + " " + I18n.t("kde.settings.mixedPortTag", { "port": (ClashStore.mixedPort > 0 ? ClashStore.mixedPort : 7897) })
            icon.name: "network-server"
            onClicked: portsDialog.loadAndOpen()
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.dnsConfig")
            description: I18n.t("kde.settings.dnsConfigDesc")
            icon.name: "network-workgroup"
            onClicked: dnsDialog.loadAndOpen()
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.coreConfig")
            description: I18n.t("kde.settings.coreConfigDesc")
            icon.name: "applications-system"
            onClicked: coreDialog.loadAndOpen()
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.externalCtrlConfig")
            description: I18n.t("kde.settings.externalCtrlConfigDesc")
            icon.name: "internet-web-browser"
            onClicked: externalCtrlDialog.loadAndOpen()
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.interfacesView")
            description: I18n.t("kde.settings.interfacesViewDesc")
            icon.name: "network-wired"
            onClicked: interfacesDialog.loadAndOpen()
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.tunnelsConfig")
            description: I18n.t("kde.settings.tunnelsConfigDesc")
            icon.name: "network-connect"
            onClicked: tunnelsDialog.loadAndOpen()
        }
    }

    // ---- Application ----
    FormCard.FormHeader {
        title: I18n.t("kde.settings.appSection")
    }

    FormCard.FormCard {
        FormCard.FormComboBoxDelegate {
            text: I18n.t("kde.settings.language")
            model: ["English", "简体中文"]
            currentIndex: I18n.language.indexOf("zh") === 0 ? 1 : 0
            enabled: Backend.ready && !VergeStore.busy
            onActivated: function (idx) {
                const code = page.languageCodes[idx] || "en";
                if (code === I18n.language)
                    return;
                I18n.setLanguage(code);
                VergeStore.patch({ "language": code });
                // Fonts and the toolkit's own strings follow the process locale.
                Notice.info(I18n.t("kde.settings.languageRestart"), "", 10000);
            }
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormComboBoxDelegate {
            text: I18n.t("kde.settings.themeMode")
            model: [
                I18n.t("kde.settings.themeSystem"),
                I18n.t("kde.settings.themeLight"),
                I18n.t("kde.settings.themeDark")
            ]
            currentIndex: Math.max(0, page.themeModes.indexOf(VergeStore.themeMode))
            enabled: Backend.ready && !VergeStore.busy
            onActivated: function (idx) {
                const mode = page.themeModes[idx] || "system";
                Backend.setColorScheme(mode);
                VergeStore.patch({ "theme_mode": mode });
            }
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormComboBoxDelegate {
            text: I18n.t("kde.settings.startPage")
            model: [
                I18n.t("kde.nav.proxies"),
                I18n.t("kde.nav.profiles"),
                I18n.t("kde.nav.connections"),
                I18n.t("kde.nav.rules"),
                I18n.t("kde.nav.logs"),
                I18n.t("kde.nav.unlock"),
                I18n.t("kde.nav.settings")
            ]
            currentIndex: {
                const raw = (VergeStore.config && VergeStore.config.start_page) ? String(VergeStore.config.start_page).replace("/", "") : "proxies";
                const idx = page.startPages.indexOf(raw);
                return idx >= 0 ? idx : 0;
            }
            enabled: Backend.ready && !VergeStore.busy
            onActivated: function (idx) {
                const p = page.startPages[idx] || "proxies";
                VergeStore.patch({ "start_page": "/" + p });
            }
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormSwitchDelegate {
            text: I18n.t("kde.settings.liteMode")
            description: I18n.t("kde.settings.liteModeDesc")
            checked: VergeStore.liteMode
            enabled: Backend.ready && !VergeStore.busy
            onToggled: VergeStore.patch({ "enable_auto_light_weight_mode": checked })
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.hotkeysConfig")
            description: I18n.t("kde.settings.hotkeysConfigDesc")
            icon.name: "configure-shortcuts"
            onClicked: hotkeysDialog.loadAndOpen()
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.trayConfig")
            description: I18n.t("kde.settings.trayConfigDesc")
            icon.name: "preferences-desktop-notification"
            onClicked: trayDialog.loadAndOpen()
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.backupConfig")
            description: I18n.t("kde.settings.backupConfigDesc")
            icon.name: "document-save-all"
            onClicked: backupDialog.loadAndOpen()
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.toolsConfig")
            description: I18n.t("kde.settings.toolsConfigDesc")
            icon.name: "speedometer"
            onClicked: toolsDialog.loadAndOpen()
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.importCvr")
            description: I18n.t("kde.settings.importCvrDesc")
            icon.name: "document-import"
            onClicked: cvrImportDialog.loadAndOpen()
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.copyEnv")
            description: I18n.t("kde.settings.copyEnvDesc")
            icon.name: "edit-copy"
            onClicked: Api.copyClashEnv().then(function () {
                Notice.success(I18n.t("kde.settings.copyEnv"), "");
            }, function (err) {
                Notice.error(I18n.t("kde.settings.copyEnv"), (err && err.detail) ? String(err.detail) : "");
            })
        }
    }

    // ---- Status & About ----
    FormCard.FormHeader {
        title: I18n.t("kde.settings.statusSection")
    }

    FormCard.FormCard {
        FormCard.FormTextDelegate {
            text: I18n.t("kde.settings.coreVersion")
            description: ClashStore.version.length > 0
                ? VergeStore.clashCore + " (" + ClashStore.version + ")"
                : VergeStore.clashCore
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormTextDelegate {
            text: I18n.t("kde.settings.runningMode")
            description: I18n.runMode(RunState.mode) + " · " + I18n.t("kde.settings.privilegedService") + I18n.colon + " " + I18n.serviceState(RunState.service)
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormTextDelegate {
            text: I18n.t("kde.settings.listenAddress")
            description: (VergeStore.config && VergeStore.config.proxy_host ? VergeStore.config.proxy_host : "127.0.0.1")
                + ":" + (ClashStore.mixedPort > 0 ? ClashStore.mixedPort : 7897)
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormTextDelegate {
            text: I18n.t("kde.settings.uptime")
            description: page.uptimeText
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormTextDelegate {
            text: I18n.t("kde.settings.rulesLoaded")
            description: String(ClashStore.ruleCount)
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormTextDelegate {
            text: I18n.t("kde.settings.appVersion")
            description: "v" + Backend.appVersion
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.restartCore")
            icon.name: "system-reboot"
            onClicked: Api.restartCore().then(function () {
                Notice.success(I18n.t("kde.settings.restartCore"), "");
            }, function (err) {
                Notice.error(I18n.t("kde.settings.restartCore"), (err && err.detail) ? String(err.detail) : "");
            })
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.openAppDir")
            icon.name: "folder-open"
            onClicked: Api.openAppDir().catch(function () {})
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.openCoreDir")
            icon.name: "folder-open"
            onClicked: Api.openCoreDir().catch(function () {})
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.openLogsDir")
            icon.name: "folder-open"
            onClicked: Api.openLogsDir().catch(function () {})
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.exportDiag")
            icon.name: "edit-copy"
            onClicked: Api.exportDiagnosticInfo().then(function () {
                Notice.success(I18n.t("kde.settings.exportDiag"), "");
            }, function (err) {
                Notice.error(I18n.t("kde.settings.exportDiag"), (err && err.detail) ? String(err.detail) : "");
            })
        }

        FormCard.FormDelegateSeparator {}

        FormCard.FormButtonDelegate {
            text: I18n.t("kde.settings.quitApp")
            icon.name: "application-exit"
            onClicked: Backend.requestQuit()
        }
    }

    // ---- M4 Parity Dialogs ----
    SystemProxyDialog { id: sysProxyDialog }
    TunDialog { id: tunDialog }
    PortsDialog { id: portsDialog }
    DnsDialog { id: dnsDialog }
    CoreDialog { id: coreDialog }
    ExternalControllerDialog { id: externalCtrlDialog }
    InterfacesDialog { id: interfacesDialog }
    TunnelsDialog { id: tunnelsDialog }
    BackupDialog { id: backupDialog }
    HotkeysDialog { id: hotkeysDialog }
    TrayDialog { id: trayDialog }
    ToolsDialog { id: toolsDialog }
    CvrImportDialog { id: cvrImportDialog }
}
