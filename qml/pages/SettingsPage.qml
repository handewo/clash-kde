// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami
import org.kde.kirigamiaddons.formcard as FormCard

import io.github.handewo.clash_kde

/**
 * Settings page built on Kirigami Addons `FormCard`, in two columns where the
 * page is wide enough for both and in one otherwise:
 * - System (system proxy, TUN, privileged service, autostart, silent start)
 * - Core (allow LAN, IPv6, unified delay, process names, log level, ports, DNS overwrite, core, GeoData, controller/CORS/WebUI, interfaces, tunnels)
 * - Application (language, theme mode, start page, hotkeys, backup/WebDAV, CVR import, copy env)
 * - Status & About (core version, running mode, listen address, uptime, rule count, restart core, restart application, folders, diagnostics, quit)
 */
FormCard.FormCardPage {
    id: page

    title: I18n.t("kde.nav.settings")

    property string uptimeText: "—"

    readonly property var logLevels: ["debug", "info", "warning", "error", "silent"]
    // The languages offered: the system's own first, then the languages Clash
    // Verge Rev offers, in its order and under the names each gives itself.
    readonly property var languages: [{ "code": "auto" }].concat(JSON.parse(Backend.languagesJson()))
    readonly property var themeModes: ["system", "light", "dark"]
    readonly property var startPages: ["proxies", "profiles", "connections", "rules", "logs", "unlock", "settings"]

    /**
     * Two columns from this width of a column on; below it the columns come
     * one under the other, in the order they are read in.
     */
    readonly property int columnMinimum: 390
    readonly property bool twoColumns: width >= columnMinimum * 2 + Kirigami.Units.largeSpacing * 2
    /**
     * The width the cards lie in: the page's own, less what the scroll view
     * keeps for the vertical scroll bar where one shows.
     */
    readonly property real cardsWidth: (flickable && flickable.width > 0 ? flickable.width : width) - leftPadding - rightPadding
    /**
     * What a column is wide: half the cards beside another, or the whole of
     * them. Taken from the cards, not from the page: a column as wide as half
     * the page would reach under the vertical scroll bar where one shows.
     */
    readonly property int columnWidth: twoColumns
        ? Math.floor((cardsWidth - Kirigami.Units.largeSpacing * 2) / 2)
        : Math.floor(cardsWidth)

    // Hooks of the headless self-test (`--smoke`): it captures the TUN settings,
    // opens the list of languages in the smallest window, where the last of
    // them has to be on show as much as the first, and exercises the DNS
    // overwrite editor.
    function smokeOpenDialog() {
        tunDialog.loadAndOpen();
    }

    function smokeCloseDialog() {
        tunDialog.close();
    }

    /** The DNS overwrite editor, for the self-test. */
    function smokeDnsEditor() {
        return dnsEditor;
    }

    /** The Core dialog, for the self-test. */
    function smokeCoreDialog() {
        return coreDialog;
    }

    /** The dialog that imports from Clash Verge Rev, for the self-test. */
    function smokeCvrImportDialog() {
        return cvrImportDialog;
    }

    /** The GeoData dialog, for the self-test. */
    function smokeGeoDataDialog() {
        return geoDataDialog;
    }

    /**
     * The page's layout for the self-test: how many columns there are, the
     * page's width, and in each column the cards from top to bottom, each with
     * the title of the header above it and the titles of its rows.
     */
    function smokeLayout(): var {
        const cut = [];
        const cutTextIn = function (item) {
            if (item.truncated === true)
                return true;
            for (let i = 0; i < item.children.length; ++i) {
                if (cutTextIn(item.children[i]))
                    return true;
            }
            return false;
        };
        const describe = function (column) {
            const out = [];
            let header = "";
            for (let i = 0; i < column.children.length; ++i) {
                const child = column.children[i];
                if (typeof child.title === "string") {
                    header = child.title;
                } else if (child.delegates !== undefined) {
                    const rows = [];
                    for (let j = 0; j < child.delegates.length; ++j) {
                        const row = child.delegates[j];
                        if (typeof row.text !== "string")
                            continue;
                        rows.push(row.text);
                        // A row whose text does not fit shows the end of it cut off.
                        if (cutTextIn(row))
                            cut.push(row.text);
                    }
                    out.push({ "header": header, "rows": rows, "top": Math.round(child.mapToItem(page.flickable.contentItem, 0, 0).y) });
                }
            }
            return out;
        };
        const place = function (column) {
            const at = column.mapToItem(page.flickable.contentItem, 0, 0);
            return [Math.round(at.x), Math.round(at.y), Math.round(column.width)];
        };
        return {
            "columns": columns.columns,
            "width": width,
            // The width the columns lie in, that of the content: the page's without the vertical scroll bar.
            "cardsWidth": Math.round(cardsWidth),
            "left": describe(leftColumn),
            "right": describe(rightColumn),
            // Where each column lies, in the content's coordinates: x, y and width.
            "leftPlace": place(leftColumn),
            "rightPlace": place(rightColumn),
            // The rows with text in them whose end is cut off.
            "cut": cut,
            // The icon of each row that has one, in the order of the rows of both columns.
            "icons": leftColumn.children.concat(rightColumn.children).filter(function (child) { return child.delegates !== undefined; })
                .map(function (card) {
                    const names = [];
                    for (let j = 0; j < card.delegates.length; ++j) {
                        const row = card.delegates[j];
                        if (typeof row.text === "string" && row.icon && typeof row.icon.name === "string" && row.icon.name.length > 0)
                            names.push(row.text + "=" + row.icon.name);
                    }
                    return names;
                }).reduce(function (all, names) { return all.concat(names); }, [])
        };
    }

    function smokeIsDialogOpen(): bool {
        return tunDialog.visible;
    }

    /** What the TUN settings dialog shows, as its section and with whether OK is on offer. */
    function smokeTunDialogState() {
        return tunDialog.smokeState();
    }

    function smokeTunDialogFill(tun) {
        tunDialog.smokeFill(tun);
    }

    function smokeTunDialogReset() {
        tunDialog.smokeReset();
    }

    /** Chooses a DNS mode in the TUN dialog as choosing it from its list does. */
    function smokeTunDialogChooseDnsMode(mode) {
        tunDialog.smokeChooseDnsMode(mode);
    }

    /** Switches Auto Route, or Auto Redirect, in the TUN dialog as clicking it does. */
    function smokeTunDialogSwitchAutoRoute(on) {
        tunDialog.smokeSwitchAutoRoute(on);
    }

    function smokeTunDialogSwitchAutoRedirect(on) {
        tunDialog.smokeSwitchAutoRedirect(on);
    }

    /** Accepts the TUN dialog as it comes from what the core runs with, as pressing OK does. */
    function smokeTunDialogAccept() {
        tunDialog.loadAndOpen();
        tunDialog.accept();
    }

    function smokeOpenLanguageList(): bool {
        const combo = page.languageCombo();
        if (!combo)
            return false;
        // Bring the row into the window, as someone opening the list has it.
        let flick = languageRow.parent;
        while (flick && flick.contentY === undefined)
            flick = flick.parent;
        if (flick) {
            const top = languageRow.mapToItem(flick.contentItem, 0, 0).y;
            flick.contentY = Math.max(flick.originY, Math.min(top - 16, flick.contentHeight - flick.height));
        }
        combo.popup.open();
        return true;
    }

    /** Where the open list of languages ends, counted from the top of the window; -1 while it is closed. */
    function smokeLanguageListBottom(): real {
        const combo = page.languageCombo();
        if (!combo || !combo.popup.visible)
            return -1;
        return combo.popup.contentItem.mapToItem(null, 0, combo.popup.contentItem.height).y;
    }

    /**
     * Whether the last language is on show in the open list once the list is
     * scrolled to its end, as it has to be when the window is too short for
     * all fifteen entries.
     */
    function smokeLanguageListReachesLast(): bool {
        const combo = page.languageCombo();
        if (!combo || !combo.popup.visible)
            return false;
        const list = combo.popup.contentItem;
        list.positionViewAtEnd();
        const last = list.itemAtIndex(list.count - 1);
        return last !== null && last.mapToItem(list, 0, last.height).y <= list.height + 0.5;
    }

    /**
     * Of the open list of languages: its first entry, the index of the chosen
     * one and what the drop-down shows for it, joined with `|`; "" while the
     * list is closed.
     */
    function smokeLanguageListChoice() {
        const combo = page.languageCombo();
        if (!combo || !combo.popup.visible)
            return "";
        return String(combo.model[0]) + "|" + combo.currentIndex + "|" + String(combo.displayText);
    }

    function smokeCloseLanguageList() {
        const combo = page.languageCombo();
        if (combo)
            combo.popup.close();
    }

    /**
     * The drop-down the form delegate keeps its list in. Where in the row the
     * library nests it differs between its versions (1.11 directly in the row,
     * 1.13 two layouts down), so the row is searched for it.
     */
    function languageCombo() {
        return languageRow.contentItem ? page.comboBoxInside(languageRow.contentItem) : null;
    }

    /**
     * Which entry the language setting names. Following the system is a
     * setting of its own; every other value is one of the bundles, whatever
     * the configuration calls it.
     */
    function selectedLanguageIndex() {
        const wanted = VergeStore.language === "auto" ? "auto" : I18n.language;
        return Math.max(0, page.languages.findIndex(function (language) { return language.code === wanted; }));
    }

    function comboBoxInside(item) {
        const items = item.children;
        for (let i = 0; i < items.length; ++i) {
            if (items[i] instanceof QQC2.ComboBox)
                return items[i];
            const deeper = page.comboBoxInside(items[i]);
            if (deeper)
                return deeper;
        }
        return null;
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

    // The cards in two columns where the page is wide enough for both: System
    // and Core at the left, Application and Status & About at the right.
    // In a narrower window they come one under the other, in that order.
    GridLayout {
        id: columns

        Layout.fillWidth: true
        columns: page.twoColumns ? 2 : 1
        columnSpacing: Kirigami.Units.largeSpacing * 2

        ColumnLayout {
            id: leftColumn

            // Both columns are given the same width: left to the grid, each
            // would get a share of the page in proportion to its own width.
            Layout.preferredWidth: page.columnWidth
            Layout.minimumWidth: page.columnWidth
            Layout.maximumWidth: page.columnWidth
            Layout.alignment: Qt.AlignTop
            spacing: 0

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

        // ---- Core ----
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
                icon.name: "network-modem"
                onClicked: portsDialog.loadAndOpen()
            }

            FormCard.FormDelegateSeparator {}

            FormCard.FormButtonDelegate {
                text: I18n.t("kde.settings.dnsConfig")
                description: I18n.t("kde.settings.dnsConfigDesc")
                icon.name: "editor"
                onClicked: dnsEditor.openDnsConfig()
            }

            FormCard.FormDelegateSeparator {}

            FormCard.FormButtonDelegate {
                text: I18n.t("kde.settings.coreConfig")
                description: I18n.t("kde.settings.coreConfigDesc")
                icon.name: "application-x-executable"
                onClicked: coreDialog.loadAndOpen()
            }

            FormCard.FormDelegateSeparator {}

            FormCard.FormButtonDelegate {
                text: I18n.t("kde.settings.geoData")
                description: I18n.t("kde.settings.geoDataDesc")
                icon.name: "globe"
                onClicked: geoDataDialog.loadAndOpen()
            }

            FormCard.FormDelegateSeparator {}

            FormCard.FormButtonDelegate {
                text: I18n.t("kde.settings.externalCtrlConfig")
                description: I18n.t("kde.settings.externalCtrlConfigDesc")
                icon.name: "external-link-symbolic"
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

        }

        ColumnLayout {
            id: rightColumn

            // Both columns are given the same width: left to the grid, each
            // would get a share of the page in proportion to its own width.
            Layout.preferredWidth: page.columnWidth
            Layout.minimumWidth: page.columnWidth
            Layout.maximumWidth: page.columnWidth
            Layout.alignment: Qt.AlignTop
            spacing: 0

        // ---- Application ----
        FormCard.FormHeader {
            title: I18n.t("kde.settings.appSection")
        }

        FormCard.FormCard {
            FormCard.FormComboBoxDelegate {
                id: languageRow
                text: I18n.t("kde.settings.language")
                model: page.languages.map(function (language) {
                    return language.code === "auto" ? I18n.t("kde.settings.languageSystem") : language.name;
                })
                currentIndex: page.selectedLanguageIndex()
                enabled: Backend.ready && !VergeStore.busy
                onActivated: function (idx) {
                    const language = page.languages[idx];
                    if (!language || idx === page.selectedLanguageIndex())
                        return;
                    I18n.setLanguage(language.code);
                    VergeStore.patch({ "language": language.code });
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

            FormCard.FormButtonDelegate {
                text: I18n.t("kde.settings.hotkeysConfig")
                description: I18n.t("kde.settings.hotkeysConfigDesc")
                icon.name: "configure-shortcuts"
                onClicked: hotkeysDialog.loadAndOpen()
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

            // What the tray's entry of this name does: the core is stopped,
            // the application starts again as it was, and this one ends.
            FormCard.FormButtonDelegate {
                text: I18n.t("kde.settings.restartApp")
                icon.name: "view-refresh"
                onClicked: Api.restartApp().then(null, function (err) {
                    Notice.error(I18n.t("kde.settings.restartApp"), (err && err.detail) ? String(err.detail) : "");
                })
            }

            FormCard.FormDelegateSeparator {}

            // The application's own directory, where its configuration lies;
            // the tray's "Open Configuration" opens it too.
            FormCard.FormButtonDelegate {
                text: I18n.t("kde.settings.openConfiguration")
                icon.name: "folder-open"
                onClicked: Api.openAppDir().catch(function () {})
            }

            FormCard.FormDelegateSeparator {}

            // As the tray names its entry for the same folder.
            FormCard.FormButtonDelegate {
                text: I18n.t("kde.settings.openLogs")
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

        }
    }

    // ---- Parity Dialogs ----
    SystemProxyDialog { id: sysProxyDialog }
    TunDialog { id: tunDialog }
    PortsDialog { id: portsDialog }
    CoreDialog { id: coreDialog }
    ExternalControllerDialog { id: externalCtrlDialog }
    InterfacesDialog { id: interfacesDialog }
    TunnelsDialog { id: tunnelsDialog }
    BackupDialog { id: backupDialog }
    HotkeysDialog { id: hotkeysDialog }
    // The DNS overwrite is edited in the editor the Profiles page edits files with.
    CodeEditorDialog { id: dnsEditor }
    GeoDataDialog { id: geoDataDialog }
    CvrImportDialog { id: cvrImportDialog }
}
