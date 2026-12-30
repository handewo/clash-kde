// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Headless M3 end-to-end self-test suite for `--smoke` (running against the
 * real `clash-core` backend + in-process `--mock-mihomo`).
 */
QtObject {
    id: runner

    required property var mainWindow

    readonly property var pages: ["proxies", "profiles", "connections", "rules", "logs", "unlock", "settings"]

    /** What the sidebar footer is told the egress address is: the self-test has no network to ask. */
    readonly property var sampleIpInfo: ({
        "ip": "203.0.113.24",
        "country": "Singapore",
        "country_code": "SG",
        "region": "Central Singapore",
        "city": "Singapore",
        "isp": "Example Hosting Ltd",
        "asn": "AS64500"
    })

    property var checks: []
    property int _pageIndex: 0
    property bool _started: false

    /** Whether a language of the interface is laid out from the right: Arabic and Persian are. */
    function rightToLeftOfLanguage(code: string): bool {
        return ["ar", "fa"].indexOf(code) >= 0;
    }

    /**
     * Whether the application reads from the right, as one does that came up
     * in Arabic or Persian. Decided once at start-up, from the language shown:
     * what lies after something then lies at its left.
     */
    readonly property bool fromTheRight: Qt.application.layoutDirection === Qt.RightToLeft

    function record(name: string, ok: bool, detail: string) {
        checks.push({
            "name": name,
            "ok": ok,
            "detail": detail || ""
        });
    }

    /**
     * Records that an icon of the application's own is bundled: its address must load as any
     * Image would, and it must be a drawing for the 16 grid.
     */
    function recordIcon(name: string, probe: Image): void {
        runner.record(name, probe.status === Image.Ready && probe.implicitWidth === 16 && probe.implicitHeight === 16,
            "status " + probe.status + ", " + probe.implicitWidth + "x" + probe.implicitHeight + " from " + probe.source);
    }

    /**
     * Loads the application's own Rules icon as any Image would. The sidebar,
     * a profile's menu and the empty Rules page take it from the same address.
     */
    readonly property Image rulesIconProbe: Image {
        source: AppIcons.rules
        visible: false
    }

    /** The same for the Script Logs icon, which the Profiles page's toolbar shows. */
    readonly property Image scriptLogsIconProbe: Image {
        source: AppIcons.scriptLogs
        visible: false
    }

    /** The same for the Script icon, in a profile's menu and on the card of the global script. */
    readonly property Image scriptIconProbe: Image {
        source: AppIcons.script
        visible: false
    }

    /** The same for the Chain Mode icon, which the Proxies page's toolbar shows. */
    readonly property Image chainIconProbe: Image {
        source: AppIcons.chain
        visible: false
    }

    readonly property Connections _readyWatch: Connections {
        target: Backend
        function onReadyChanged() {
            if (Backend.ready && !runner._started)
                runner._kickoff();
        }
    }

    Component.onCompleted: {
        if (Backend.ready && !runner._started)
            runner._kickoff();
    }

    function _kickoff() {
        _started = true;
        startDelay.start();
    }

    readonly property Timer startDelay: Timer {
        interval: 600
        repeat: false
        onTriggered: runner._runChecks()
    }

    property var _editor: null
    property var _editorOpened: null
    property var _editorDown: null
    property var _editorSize: null
    property string _smokeProfileUid: ""
    property string _savedElsewhere: ""
    property var _resumeEditor: null
    /** Which file a stand-in was asked to hand over to another program, for the DNS editor's check. */
    property var _handedOver: null
    /** The icons of the Settings rows the last check saw, for its report. */
    property string _settingsIcons: ""

    /** Resolves once the editor has laid its text out after a change. */
    readonly property Timer editorTimer: Timer {
        interval: 300
        onTriggered: {
            const resume = _resumeEditor;
            _resumeEditor = null;
            if (resume)
                resume();
        }
    }

    function _editorWait(): var {
        return new Promise(function (resolve) {
            _resumeEditor = resolve;
            editorTimer.start();
        });
    }

    property var _resumeTheme: null

    readonly property Timer themeTimer: Timer {
        interval: 250
        repeat: false
        onTriggered: {
            const resume = runner._resumeTheme;
            runner._resumeTheme = null;
            if (resume)
                resume();
        }
    }

    function _themeWait(): var {
        return new Promise(function (resolve) {
            runner._resumeTheme = resolve;
            runner.themeTimer.start();
        });
    }

    readonly property SystemPalette palette: SystemPalette {}

    /**
     * The colours the window shows, as one line: the theme of the window and
     * of its page, then the palette.
     */
    function themeColours(): string {
        const window = runner.mainWindow;
        const page = window.pageStack.currentItem;
        return [window.Kirigami.Theme.backgroundColor, window.Kirigami.Theme.textColor,
                page.Kirigami.Theme.backgroundColor, page.Kirigami.Theme.textColor,
                palette.window, palette.windowText, palette.base, palette.highlight].join(" ");
    }

    /** What the window shows after the theme has been set to `mode`. */
    function _themeShown(mode: string): var {
        Backend.setColorScheme(mode);
        return _themeWait().then(function () {
            return themeColours();
        });
    }

    /**
     * The theme setting, changed while the window is on show: a theme of the
     * application's own (Breeze Dark, Breeze Light) is in force in the window
     * and in its page and in the palette, and following the session gives the
     * session's colours back. The run goes on in the theme it was started
     * with; what that was is recorded for the script, which starts the
     * application again with a theme chosen before, and looks at the
     * application's settings file after it.
     */
    function _themeChecks(): var {
        const start = themeColours();
        record("themeAtStart", true, start);
        const dark = "#202326 #fcfcfc #202326 #fcfcfc #202326 #fcfcfc #141618 #3daee9";
        const light = "#eff0f1 #232629 #eff0f1 #232629 #eff0f1 #232629 #ffffff #3daee9";
        // Which colours are the session's is read after following it: a run
        // may start with a theme of the application's own.
        let session = "";
        return _themeShown("system").then(function (shown) {
            session = shown;
            return _themeShown("dark");
        }).then(function (shown) {
            record("themeDark", shown === dark, shown);
            return _themeShown("light");
        }).then(function (shown) {
            record("themeLight", shown === light, shown);
            return _themeShown("system");
        }).then(function (shown) {
            record("themeSystem", shown === session, shown === session ? "the session's colours" : shown + ", not " + session);
            Backend.setColorScheme(VergeStore.themeMode);
            return _themeWait();
        }).then(function () {
            const shown = themeColours();
            record("themeRestored", shown === start, shown === start ? VergeStore.themeMode : shown + ", not " + start);
        });
    }

    /** Whether the cursor is on the lines the editor shows. */
    function _cursorShows(state: var): bool {
        return state.cursorTop >= state.y - 1 && state.cursorBottom <= state.y + state.view + 1;
    }

    function _scrollDetail(state: var): string {
        return "cursor at line " + (state.cursorTop / Math.max(1, state.cursorBottom - state.cursorTop)).toFixed(0)
            + " of " + state.view + "px shown, scrolled " + state.y.toFixed(0) + "px";
    }

    function _findGroup(name: string): var {
        for (let i = 0; i < ProxyStore.groups.length; ++i) {
            if (ProxyStore.groups[i] && ProxyStore.groups[i].name === name)
                return ProxyStore.groups[i];
        }
        return null;
    }

    function _runChecks() {
        record("backendReady", Backend.ready === true, "Backend.ready=" + Backend.ready);
        record("trayAvailable", Backend.trayAvailable === true, "Backend.trayAvailable=" + Backend.trayAvailable);
        record("coreRunning", RunState.coreRunning === true, "mode=" + RunState.mode);
        mainWindow.globalDrawer.footer.smokeShowIpInfo(sampleIpInfo);

        // 1. i18n en <-> zh live check. Both sides are set explicitly: a fresh
        //    configuration takes the session's language, whatever it is.
        I18n.setLanguage("en");
        const enTitle = I18n.t("kde.nav.proxies");
        I18n.setLanguage("zh");
        const zhTitle = I18n.t("kde.nav.proxies");
        const zhHelper = I18n.t("kde.settings.systemProxy") + I18n.runMode("NotRunning") + I18n.serviceState("notInstalled")
            + I18n.unlockStatus("No (IP Banned)") + I18n.colon + I18n.t("kde.profiles.usage", { "used": "1", "total": "2" });
        record("i18nSwitch", enTitle === "Proxies" && zhTitle === "代理", enTitle + " / " + zhTitle);
        record("i18nHelpers", zhHelper === "系统代理未运行未安装不可用：1 / 2", zhHelper);

        // Every language the Settings offer loads through that same path, in
        // the name it is offered under, and shows its own words for what is on
        // show first: the pages and the outbound modes. Three of the six may
        // be the same as the English, for a language that writes "Global" and
        // "TUN" as English does.
        const problems = [];
        const languages = JSON.parse(Backend.languagesJson());
        const firstShown = ["kde.nav.settings", "kde.outbound.rule", "kde.outbound.global", "kde.outbound.direct",
            "kde.toolbar.systemProxy", "kde.toolbar.tun"];
        I18n.setLanguage("en");
        const english = [];
        for (let k = 0; k < firstShown.length; ++k)
            english.push(I18n.t(firstShown[k]));
        for (let i = 0; i < languages.length; ++i) {
            const code = languages[i].code;
            I18n.setLanguage(code);
            if (I18n.language !== code)
                problems.push(code + " loads as " + I18n.language);
            let own = 0;
            for (let k = 0; k < firstShown.length; ++k) {
                const text = I18n.t(firstShown[k]);
                if (text === firstShown[k] || text === "")
                    problems.push(code + " has no " + firstShown[k]);
                else if (text !== english[k])
                    own++;
            }
            if (code !== "en" && own < 3)
                problems.push(code + " shows English: " + own + " of 6 its own");
        }
        record("languagesLoad", problems.length === 0, languages.length + " offered" + (problems.length === 0 ? "" : ": " + problems.join("; ")));
        // Following the system is a setting of its own: it loads one of the
        // bundles, the one the system's locale names.
        const systemCode = Backend.normalizeLocale("auto");
        I18n.setLanguage("auto");
        const followsSystem = I18n.language === systemCode
            && languages.some(function (language) { return language.code === systemCode; })
            && I18n.t("kde.nav.proxies") !== "kde.nav.proxies";
        record("followsSystem", followsSystem, "auto loads " + I18n.language + " for the system's " + systemCode);
        // Leave the UI in the language the run was asked to screenshot, under
        // the name of the bundle it is: "zhtw" must not load the Simplified one,
        // and an alias such as "ja" is the Japanese bundle, "jp".
        const asked = Backend.smokeLanguage.length > 0 ? Backend.smokeLanguage : "en";
        const wanted = Backend.normalizeLocale(asked);
        I18n.setLanguage(asked);
        record("runLanguage", I18n.language === wanted, asked + " loads as " + I18n.language + (I18n.language === wanted ? "" : ", not " + wanted));
        // The layout follows the language the application came up in: from the
        // right for Arabic and Persian, from the left for every other language.
        const fromTheRight = runner.rightToLeftOfLanguage(wanted);
        record("layoutDirection", fromTheRight === runner.fromTheRight,
            wanted + " is laid out " + (fromTheRight ? "from the right" : "from the left")
            + "; the application says " + (runner.fromTheRight ? "from the right" : "from the left"));
        // The sidebar is resized by a handle on its border with the pages: it
        // lies there, follows a drag away from the edge of the window the
        // sidebar lies at, and stops at the sidebar's least width.
        {
            const middle = function (place) { return (place.handleLeft + place.handleRight) / 2; };
            const before = mainWindow.smokeSidebarBorder();
            const lies = Math.abs(middle(before) - before.border) <= 1;
            mainWindow.smokeDragSidebar(before.border, before.border + (runner.fromTheRight ? -40 : 40));
            const after = mainWindow.smokeSidebarBorder();
            const follows = after.sidebarWidth === before.sidebarWidth + 40 && Math.abs(middle(after) - after.border) <= 1;
            mainWindow.smokeDragSidebar(after.border, after.border + (runner.fromTheRight ? 400 : -400));
            const least = mainWindow.smokeSidebarBorder();
            const stops = least.sidebarWidth === mainWindow.minSidebarWidth && Math.abs(middle(least) - least.border) <= 1;
            mainWindow.sidebarWidth = before.sidebarWidth;
            record("sidebarResizeHandle", lies && follows && stops,
                "the border at x " + Math.round(before.border) + ", the handle " + Math.round(before.handleLeft) + ".." + Math.round(before.handleRight)
                + "; dragged 40 px away from the window's edge: " + before.sidebarWidth + " -> " + after.sidebarWidth + " px"
                + (Math.abs(middle(after) - after.border) <= 1 ? "" : ", the handle " + Math.round(middle(after) - after.border) + " px off the border")
                + "; dragged 400 px towards it: " + least.sidebarWidth + " px (at least " + mainWindow.minSidebarWidth + ")"
                + (Math.abs(middle(least) - least.border) <= 1 ? "" : ", the handle " + Math.round(middle(least) - least.border) + " px off the border"));
        }

        // 2. Config round-trip & structured unknown-command failure
        Api.getVergeConfig().then(function (cfg) {
            const valid = Boolean(cfg && typeof cfg === "object" && cfg.clash_core);
            record("getVergeConfig", valid, valid ? ("clash_core=" + cfg.clash_core) : JSON.stringify(cfg));
        }, function (err) {
            record("getVergeConfig", false, JSON.stringify(err));
        }).then(function () {
            return Api.invoke("no_such_smoke_command", {}).then(function () {
                record("unknownCommandFailure", false, "unexpectedly succeeded");
            }, function (err) {
                const detail = (err && err.detail) ? String(err.detail) : "";
                record("unknownCommandFailure", detail.indexOf("unknown command") >= 0, detail);
            });
        }).then(function () {
            // 3. Create a real local YAML profile and verify it appears + activates
            const sampleYaml = "proxies: []\nproxy-groups: []\nrules:\n  - MATCH,DIRECT\n";
            return ProfilesStore.createItem({
                "type": "local",
                "name": "Smoke Profile",
                "desc": "Generated during M3 smoke check"
            }, sampleYaml).then(function () {
                const created = ProfilesStore.selectableItems.find(function (p) {
                    return p && p.name === "Smoke Profile";
                });
                const exists = Boolean(created && created.uid);
                record("profileCreated", exists, exists ? ("uid=" + created.uid) : "missing");
                if (exists) {
                    const uid = String(created.uid);
                    runner._smokeProfileUid = uid;
                    const mergeBefore = created.option ? created.option.merge : null;
                    // The files a profile keeps next to its own, which its card's menu opens:
                    // rules, proxies and proxy groups to add or take out, and the config and
                    // script that extend it. A subscription's own file is replaced on every
                    // update; these are not.
                    const own = ["rules", "proxies", "groups", "merge", "script"];
                    record("profileKeepsOwnFiles", own.every(function (kind) {
                        return typeof created.option[kind] === "string" && created.option[kind].length > 0;
                    }), own.map(function (kind) { return kind + "=" + (created.option[kind] || "none"); }).join(", "));
                    const rulesFile = String(created.option.rules);
                    return ProfilesStore.patchItem(uid, {
                        "name": "Smoke Profile",
                        "desc": "Renamed & verified",
                        "option": { "update_interval": 1440 }
                    }).then(function () {
                        const updated = ProfilesStore.selectableItems.find(function (p) { return p && p.uid === uid; });
                        const ok = Boolean(
                            updated
                            && updated.desc === "Renamed & verified"
                            && (!mergeBefore || (updated.option && updated.option.merge === mergeBefore))
                        );
                        record("profileRenamedPreservingOptions", ok, updated ? ("desc=" + updated.desc) : "missing");
                        return ProfilesStore.select(uid);
                    }).then(function () {
                        // A list misspelt in the profile's rules file is refused and the file stays
                        // as it was: the core would take the file without a word and never see
                        // the list. A rule put in front through that file comes out in the
                        // configuration the core is given, ahead of the profile's own rules.
                        return Api.readProfileFile(rulesFile).then(function (before) {
                            const misspelt = Api.saveProfileFile(rulesFile, "preprend:\n  - DOMAIN,smoke.example,DIRECT\n");
                            return misspelt.then(function () {
                                runner._misspeltList = "was saved";
                            }, function (err) {
                                runner._misspeltList = (err && err.code === "PROFILE_FILE_INVALID") ? String(err.detail || "") : "refused without a reason";
                            }).then(function () {
                                return Api.readProfileFile(rulesFile).then(function (after) {
                                    const kept = after === before;
                                    runner.record("misspeltListRefused",
                                        runner._misspeltList.indexOf("unknown list \"preprend\"") === 0 && kept,
                                        runner._misspeltList + (kept ? ", file as before" : ", file changed"));
                                    return Api.saveProfileFile(rulesFile, "prepend:\n  - DOMAIN-SUFFIX,smoke.example,DIRECT\n");
                                });
                            });
                        }).then(function (outcome) {
                            runner._rulesFileSaved = outcome ? String(outcome.status) : "nothing";
                            return Api.getRuntimeYaml();
                        }, function (err) {
                            runner._rulesFileSaved = (err && err.detail) ? String(err.detail) : "failed";
                            return Api.getRuntimeYaml();
                        }).then(function (yaml) {
                            const text = typeof yaml === "string" ? yaml : "";
                            const mine = text.indexOf("DOMAIN-SUFFIX,smoke.example,DIRECT");
                            const own = text.indexOf("MATCH,DIRECT");
                            runner.record("rulesFileReachesRuntime", runner._rulesFileSaved === "valid" && mine >= 0 && own > mine,
                                "saved: " + runner._rulesFileSaved + ", the rule at " + mine + ", MATCH,DIRECT at " + own);
                        });
                    });
                }
                return Promise.resolve();
            }, function (err) {
                record("profileCreated", false, JSON.stringify(err));
            });
        }).then(function () {
            // 3b. The editor over a long file: the editor scrolls, by its page keys too, and
            //     shows what another program saves to the file once the window is active again.
            const uid = runner._smokeProfileUid;
            mainWindow.switchPage("profiles");
            runner._editor = mainWindow.pageStack.currentItem.smokeEditor();
            let lines = [];
            for (let i = 1; i <= 400; ++i)
                lines.push("  - DOMAIN-SUFFIX,site" + i + ".example,DIRECT");
            runner._editor.smokeOpenWith(uid, "rules:\n" + lines.join("\n") + "\n");
            return runner._editorWait();
        }).then(function () {
            const opened = runner._editor.smokeScrollState();
            runner._editorOpened = opened;
            // A wheel over the editor scrolls the editor: the dialog's own scroll view is not the scrollable one.
            runner.record("editorScrollsItself", !opened.dialogScrolls && opened.editorScrolls && opened.y === 0,
                runner._scrollDetail(opened));
            runner._editor.movePage(true, false);
            return runner._editorWait();
        }).then(function () {
            const down = runner._editor.smokeScrollState();
            const by = down.cursorTop - runner._editorOpened.cursorTop;
            const view = runner._editorOpened.view;
            runner.record("editorPageDown", down.cursor > runner._editorOpened.cursor && runner._cursorShows(down)
                && by >= view * 0.6 && by <= view + 1,
                "the cursor moved " + by.toFixed(0) + "px of a view " + view + "px high; " + runner._scrollDetail(down));
            runner._editor.movePage(true, false);
            return runner._editorWait();
        }).then(function () {
            const down = runner._editor.smokeScrollState();
            runner._editorDown = down;
            runner.record("editorFollowsCursor", down.y > 0 && runner._cursorShows(down), runner._scrollDetail(down));
            runner._editor.movePage(false, false);
            return runner._editorWait();
        }).then(function () {
            const up = runner._editor.smokeScrollState();
            runner.record("editorPageUp", up.cursor < runner._editorDown.cursor && runner._cursorShows(up)
                && up.cursorTop < runner._editorDown.cursorTop,
                "the cursor moved back " + (runner._editorDown.cursorTop - up.cursorTop).toFixed(0) + "px; " + runner._scrollDetail(up));
            // Another program saves to the file; the window is active again.
            const uid = runner._smokeProfileUid;
            return Api.readProfileFile(uid).then(function (text) {
                runner._savedElsewhere = text + "# saved by another program\n";
                return Api.saveProfileFile(uid, runner._savedElsewhere);
            }).then(function () {
                return runner._editorWait();
            }).then(function () {
                return runner._editor.smokeSavedElsewhere();
            });
        }).then(function (shown) {
            runner.record("editorShowsSavedElsewhere", shown === runner._savedElsewhere,
                shown === runner._savedElsewhere ? "the editor shows the saved text" : "the editor still shows what it had");
            // The header's button makes the dialog take the whole window, and gives it its own size back.
            runner._editorSize = runner._editor.smokeSize();
            const button = runner._editor.smokeExpandButton();
            if (!button) {
                runner.record("editorMaximizes", false, "the header has no such button");
            } else {
                button.clicked();
            }
            return runner._editorWait();
        }).then(function () {
            const editor = runner._editor;
            if (!editor)
                return;
            const expanded = editor.smokeSize();
            // The whole window but for a margin, and the editor has taken all that the dialog grew.
            const before = runner._editorSize;
            const whole = expanded.expanded
                && expanded.width >= mainWindow.width - 18
                && expanded.height >= mainWindow.height - 34
                && expanded.editorWidth - before.editorWidth >= expanded.width - before.width - 2
                && expanded.editorHeight - before.editorHeight >= expanded.height - before.height - 2
                && expanded.editorWidth > before.editorWidth && expanded.editorHeight > before.editorHeight;
            runner.record("editorMaximizes", whole,
                "dialog " + before.width + "x" + before.height + " -> " + expanded.width + "x" + expanded.height
                + ", editor " + before.editorWidth + "x" + before.editorHeight + " -> " + expanded.editorWidth + "x" + expanded.editorHeight
                + ", window " + mainWindow.width + "x" + mainWindow.height);
            editor.smokeExpandButton().clicked();
            return runner._editorWait();
        }).then(function () {
            const editor = runner._editor;
            if (!editor)
                return;
            const restored = editor.smokeSize();
            const back = !restored.expanded && Math.abs(restored.width - runner._editorSize.width) <= 1
                && Math.abs(restored.height - runner._editorSize.height) <= 1 && !EditorView.expanded;
            runner.record("editorRestores", back,
                "dialog " + restored.width + "x" + restored.height + ", was " + runner._editorSize.width + "x" + runner._editorSize.height
                + (back ? "" : ", the choice is kept as " + EditorView.expanded));
            editor.close();
            mainWindow.switchPage("proxies");
        }).then(function () {
            // 4. Refresh proxies, switch Proxy -> Singapore 01, verify `now` updates
            // A manual reload reports its outcome: reloading alone changes nothing visible.
            let egressBeforeSwitch = "";
            return ProxyStore.refresh(true).then(function () {
                runner.record("manualRefreshReports", Notice.items.some(function (item) {
                    return item.text === I18n.t("kde.proxies.refreshed");
                }), JSON.stringify(Notice.items));
                const hasGroups = ProxyStore.groups.length >= 3;
                record("proxyGroupsLoaded", hasGroups, "groups=" + ProxyStore.groups.length);
                egressBeforeSwitch = mainWindow.globalDrawer.footer.egressKey;
                return ProxyStore.switchNode("Proxy", "Singapore 01");
            }).then(function () {
                const grp = _findGroup("Proxy");
                const now = grp ? String(grp.now || "") : "";
                const memberCount = (grp && grp.members && typeof grp.members.length === "number") ? grp.members.length : 0;
                record("proxyNodesRendered", memberCount >= 5, "Proxy.members=" + memberCount);
                record("switchProxyNode", now === "Singapore 01", "Proxy.now=" + now);
                // Another node is another egress address: the sidebar footer forgets the old one and looks it up again.
                const footer = mainWindow.globalDrawer.footer;
                record("footerReschedulesIp", footer.egressKey !== egressBeforeSwitch && footer.ipLookupTimer.running && footer.ipText.length === 0, footer.egressKey);
                // The footer shows the node chosen in the egress group beside the profile's name.
                record("footerShowsSelectedProxy", Boolean(footer.egressGroup) && footer.egressGroup.name === "Proxy"
                    && footer.selectedProxyText === "Singapore 01" && footer.nodeNameLabel.visible && footer.nodeNameLabel.width > 0,
                    footer.selectedProxyText + " in a label " + footer.nodeNameLabel.width.toFixed(0) + " px wide");
                // What the lookup would answer, as far as this run is concerned.
                footer.smokeShowIpInfo(sampleIpInfo);
                // A group chosen there leads on to the node it has picked itself.
                return ProxyStore.switchNode("Proxy", "Auto").then(function () {
                    const chain = footer.selectedProxyText;
                    record("footerFollowsSelectedGroup", chain === "Auto → Hong Kong 01", chain);
                    return ProxyStore.switchNode("Proxy", "Singapore 01");
                }).then(function () {
                    // Switching again forgot the address: show what the lookup would answer once more.
                    footer.smokeShowIpInfo(sampleIpInfo);
                });
            });
        }).then(function () {
            // 5. Measure delay on Tokyo 01 against mock mihomo
            return Delay.testNode("Proxy", { "name": "Tokyo 01" }, "").then(function (ms) {
                record("delayTest", ms > 0, "Tokyo 01=" + ms + "ms");
            });
        }).then(function () {
            // 6. Verify rules loaded
            return ClashStore.refresh().then(function () {
                record("rulesLoaded", ClashStore.ruleCount >= 10, "rules=" + ClashStore.ruleCount);
            });
        }).then(function () {
            // 6b. Whether the core looks up the program behind each connection, as the
            //     Settings page switches it. The core's own default leaves the Process column empty.
            return ClashStore.patchConfig({ "find-process-mode": "strict" }).then(function () {
                const off = ClashStore.findProcessMode === "strict";
                return ClashStore.patchConfig({ "find-process-mode": "always" }).then(function () {
                    record("processNamesSwitch", off && ClashStore.findProcessMode === "always",
                        "strict -> " + off + ", always -> " + (ClashStore.findProcessMode === "always") + " (reported: " + ClashStore.findProcessMode + ")");
                });
            }, function (err) {
                record("processNamesSwitch", false, JSON.stringify(err));
            });
        }).then(function () {
            // 7. M4 parity checks: unlock items, QR SVG, share links, proxy providers, CVR detect, the theme setting
            record("proxyProvidersLoaded", ProxyStore.providers.length >= 1, "providers=" + ProxyStore.providers.length);
            return runner._themeChecks().then(function () {
                return Promise.all([
                UnlockStore.load().then(function (list) {
                    record("unlockItemsLoaded", list.length >= 10, "unlock=" + list.length);
                }),
                Api.encodeQrSvg("https://example.com/sub?token=abc").then(function (svg) {
                    record("qrSvgEncoded", String(svg).indexOf("<svg ") === 0, "len=" + String(svg).length);
                }),
                Api.parseShareLinks("trojan://secret@hk.example.com:443#TestNode").then(function (res) {
                    record("shareLinkParsed", Boolean(res && res.count === 1), "count=" + (res ? res.count : 0));
                }),
                Api.detectClashVergeRevData(null).then(function (res) {
                    record("cvrDetectCallable", Boolean(res && typeof res.path === "string"), "found=" + Boolean(res && res.found));
                })
                ]);
            });
        }).then(function () {
            // Start live streams so Connections & Logs pages render real rows.
            ConnectionsStore.start();
            Logs.start("debug");
            streamWarmupTimer.start();
        });
    }

    readonly property Timer streamWarmupTimer: Timer {
        interval: 750
        repeat: false
        onTriggered: {
            runner.record("connectionsStream", ConnectionsStore.activeList.length > 0, "active=" + ConnectionsStore.activeList.length);
            runner.record("logsStream", Logs.entries.length > 0, "entries=" + Logs.entries.length);
            // The sidebar footer shows the address with where it is and who runs it.
            const footer = runner.mainWindow.globalDrawer.footer;
            const where = runner.sampleIpInfo.city + "  ·  " + runner.sampleIpInfo.isp;
            runner.record("footerShowsIp", footer.ipText === runner.sampleIpInfo.ip && footer.ipWhere === where,
                footer.ipStatusText + " / " + footer.ipWhere);
            runner._pageIndex = 0;
            runner._captureNextPage();
        }
    }

    /**
     * Records whether every column of the Connections table sits under its
     * heading. The table gives columns up as the page gets narrower, so this is
     * checked at each width the run looks at.
     */
    function _checkConnectionsTable(name: string) {
        const page = runner.mainWindow.pageStack.currentItem;
        const off = page.smokeColumnsAligned();
        // However narrow the page, every column is on show and none is narrower than its minimum.
        const widths = [];
        let narrowest = true;
        for (let i = 0; i < page.columns.length; ++i) {
            const id = page.columns[i];
            if (page.columnWidth(id) < page.columnMin(id))
                narrowest = false;
            widths.push(id + " " + page.columnWidth(id));
        }
        runner.record(name, off === "" && narrowest,
            widths.join(", ") + ", table " + page.tableWidth + "px in a list of " + page.smokeListWidth() + "px"
                + (off === "" ? "" : ", " + off) + (narrowest ? "" : ", a column below its minimum"));
    }

    /**
     * Records whether every column of the Logs table sits under its heading
     * and the columns come in the order they are read in, from the side the
     * page starts at, and whether the lines between them follow a drag: the
     * column a line is dragged away from that side grows by as much, and the
     * column before a line dragged towards it gives as much. The columns are
     * as they were afterwards.
     */
    function _checkLogsTable(name: string) {
        const page = runner.mainWindow.pageStack.currentItem;
        const off = page.smokeColumnsAligned();
        // Towards where the table goes on from where it starts.
        const on = runner.fromTheRight ? -1 : 1;
        const timeLine = page.smokeColumnLineX("time");
        const levelLine = page.smokeColumnLineX("level");
        const ordered = (levelLine - timeLine) * on > 0;
        const timeBefore = page.dateColWidth;
        const levelBefore = page.levelColWidth;
        // The line right of Time, 40 px on: Time grows by as much and Level keeps its width.
        page.smokeDragColumnLine("time", 40 * on);
        const timeGrew = page.dateColWidth - timeBefore;
        const timeLineMoved = (page.smokeColumnLineX("time") - timeLine) * on;
        const levelKept = page.levelColWidth === levelBefore;
        const offAfterTime = page.smokeColumnsAligned();
        // The line right of Level, 10 px back: Level gives as much to Message.
        const levelLineNow = page.smokeColumnLineX("level");
        page.smokeDragColumnLine("level", -10 * on);
        const levelGave = levelBefore - page.levelColWidth;
        const levelLineMoved = (page.smokeColumnLineX("level") - levelLineNow) * on;
        const offAfterLevel = page.smokeColumnsAligned();
        page.dateColWidth = timeBefore;
        page.levelColWidth = levelBefore;
        const problems = [];
        if (off !== "")
            problems.push(off);
        if (!ordered)
            problems.push("the columns do not come in the order they are read in: time line at " + timeLine + ", level line at " + levelLine);
        if (!(timeGrew === 40 && levelKept && Math.abs(timeLineMoved - 40) <= 0.5 && offAfterTime === ""))
            problems.push("Time's line dragged 40 px on: time " + timeBefore + " -> " + (timeBefore + timeGrew) + ", level " + levelBefore + " -> "
                + page.levelColWidth + ", the line moved " + timeLineMoved.toFixed(1) + "px" + (offAfterTime === "" ? "" : ", " + offAfterTime));
        if (!(levelGave === 10 && Math.abs(levelLineMoved + 10) <= 0.5 && offAfterLevel === ""))
            problems.push("Level's line dragged 10 px back: level " + levelBefore + " -> " + (levelBefore - levelGave) + ", the line moved "
                + levelLineMoved.toFixed(1) + "px" + (offAfterLevel === "" ? "" : ", " + offAfterLevel));
        runner.record(name, problems.length === 0, (problems.length === 0
            ? "every column under its heading, time " + timeBefore + " px, level " + levelBefore + " px, in the order they are read in; the lines follow a drag"
            : problems.join("; ")));
    }

    function _captureNextPage() {
        if (_pageIndex >= pages.length) {
            _startNarrowPass();
            return;
        }
        const pageId = pages[_pageIndex];
        mainWindow.switchPage(pageId);
        pagePaintTimer.start();
    }

    readonly property Timer pagePaintTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: {
            const pageId = runner.pages[runner._pageIndex];
            const path = Backend.smokeDir + "/" + pageId + ".png";
            const captured = Backend.captureWindow(path);
            runner.record("page:" + pageId, captured && runner.mainWindow.currentPageId === pageId, path);
            if (pageId === "connections")
                runner._checkConnectionsTable("connectionsColumnsAlign");
            if (pageId === "logs")
                runner._checkLogsTable("logsColumnsAlign");
            if (pageId === "settings") {
                // A number in front of every unit, whatever the language writes for
                // them and whether it puts a space between (Korean writes none).
                const uptime = String(mainWindow.pageStack.currentItem.uptimeText);
                runner.record("uptimeShown", /^\d+ ?\D+( \d+ ?\D+)*$/.test(uptime), uptime);
            }
            runner._pageIndex++;
            runner._captureNextPage();
        }
    }

    /** Pages with a filter bar, checked in the smallest-window pass below. */
    readonly property var toolbarPages: ["proxies", "connections", "rules", "logs"]

    /** Sidebar widths (px) of that pass: the default, then the widest, which leaves the pages their narrowest. */
    readonly property var narrowSidebarWidths: [220, 360]

    property int _narrowPage: 0
    property int _narrowWidth: 0
    property size _sizeBeforeNarrow
    property int _sidebarBeforeNarrow: 0

    /**
     * Smallest-window pass: the window at its minimum size. A filter bar must
     * still keep every control inside the window instead of cutting the last
     * ones off.
     */
    function _startNarrowPass() {
        _sizeBeforeNarrow = Qt.size(mainWindow.width, mainWindow.height);
        _sidebarBeforeNarrow = mainWindow.sidebarWidth;
        _narrowPage = 0;
        _narrowWidth = 0;
        mainWindow.width = mainWindow.minSafeWidth;
        mainWindow.height = mainWindow.minSafeHeight;
        _captureNextNarrow();
    }

    function _captureNextNarrow() {
        if (_narrowPage >= toolbarPages.length) {
            _narrowPage = 0;
            _narrowWidth++;
        }
        if (_narrowWidth >= narrowSidebarWidths.length) {
            // The window is still at its minimum: the list of languages has to fit in it.
            mainWindow.switchPage("settings");
            languageListTimer.start();
            return;
        }
        mainWindow.sidebarWidth = narrowSidebarWidths[_narrowWidth];
        mainWindow.switchPage(toolbarPages[_narrowPage]);
        narrowPaintTimer.start();
    }

    /**
     * Opens the list of languages while the window is at its minimum size.
     * Fifteen entries: the last has to be on show there as much as the first.
     * Following the system comes first and is what a new configuration
     * chooses. Closes the list and gives the window its size back.
     */
    readonly property Timer languageListTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: {
            const page = runner.mainWindow.pageStack.currentItem;
            const opened = page.smokeOpenLanguageList();
            runner.record("languageListOpens", opened, opened ? "" : "the Settings page has no list of languages");
            languageListPaintTimer.start();
        }
    }

    readonly property Timer languageListPaintTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: {
            const page = runner.mainWindow.pageStack.currentItem;
            const bottom = page.smokeLanguageListBottom();
            const captured = Backend.captureWindow(Backend.smokeDir + "/narrow-settings-language-list.png");
            runner.record("languageListFits", bottom >= 0 && bottom <= mainWindow.height + 0.5 && captured,
                bottom < 0 ? "the list did not open" : "the list ends at y=" + Math.round(bottom) + " in a window " + Math.round(mainWindow.height) + " high");
            // The window is too short for all the entries: the list scrolls, and its end is reached.
            runner.record("languageListReachesLast", page.smokeLanguageListReachesLast(), "scrolled to the last language");
            // Following the system is the first entry, and the one a new
            // configuration comes with.
            const choice = page.smokeLanguageListChoice();
            const follow = I18n.t("kde.settings.languageSystem");
            runner.record("followsSystemOffered", choice === follow + "|0|" + follow, "the list shows " + choice);
            page.smokeCloseLanguageList();
            mainWindow.sidebarWidth = runner._sidebarBeforeNarrow;
            mainWindow.width = runner._sizeBeforeNarrow.width;
            mainWindow.height = runner._sizeBeforeNarrow.height;
            runner._startColumnResizeCheck();
        }
    }

    readonly property Timer narrowPaintTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: {
            const pageId = runner.toolbarPages[runner._narrowPage];
            const sidebar = runner.narrowSidebarWidths[runner._narrowWidth];
            const page = runner.mainWindow.pageStack.currentItem;
            const bar = page ? page.header : null;
            const layout = (bar && bar.contentItem) ? bar.contentItem : null;
            const outside = _controlsOutside(layout);
            const path = Backend.smokeDir + "/narrow-" + pageId + "-" + sidebar + ".png";
            const captured = Backend.captureWindow(path);
            const detail = (outside === null)
                ? "the page has no filter bar"
                : ("bar " + Math.round(layout.width) + "px wide, " + (outside === "" ? "all controls inside" : "cut off:" + outside));
            runner.record("narrowBar:" + pageId + "@" + sidebar, outside === "" && captured, detail);
            if (pageId === "logs") {
                // How the Logs bar is laid out besides. On two rows the field has the
                // bar to itself and the levels start at the bar's edge, the one the
                // layout starts at; on one row the levels end at the far edge and the
                // field kept its least width.
                const shape = page.smokeBarShape();
                // Where the levels start and end, counted from the layout's own side.
                const start = runner.fromTheRight ? shape.bar - shape.x - shape.width : shape.x;
                const end = runner.fromTheRight ? shape.bar - shape.x : shape.x + shape.width;
                const laidOut = shape.rows === 2
                    ? shape.field >= Math.min(360, shape.bar) - 1 && start <= 1 && end <= shape.bar + 0.5
                    : shape.field >= 119.5 && end <= shape.bar + 0.5 && shape.lines === 1;
                runner.record("logsBarLaysOut@" + sidebar, laidOut, (laidOut ? "" : "not laid out: ") + shape.text + (laidOut ? "" : "; " + shape.sizes));
            }
            if (pageId === "logs") {
                const columnsOff = page.smokeColumnsAligned();
                runner.record("narrowLogsColumns@" + sidebar, columnsOff === "" && captured,
                    columnsOff === "" ? "every column under its heading" : columnsOff);
            }
            if (pageId === "connections") {
                runner._checkConnectionsTable("narrowConnectionsColumns@" + sidebar);
                if (page.smokeTableOverflow() === 0) {
                    // The columns are squeezed into the window here. Move the line between
                    // Rule and Chain 30 px to the left: as far as Rule's minimum allows.
                    runner._squeezedDrag = true;
                    runner._ruleShown = page.columnWidth("rule");
                    runner._chainShown = page.columnWidth("chain");
                    page.beginColumnDrag("rule");
                    // 30 px towards where Rule's text starts: its left, or its right when the page reads from there.
                    page.smokeDragColumnLine("rule", page.smokeFromTheRight() ? 30 : -30);
                    page.endColumnDrag();
                } else {
                    // Even the minimums do not fit: the table is wider than the window.
                    // It shows its start, wherever the page reads from: the first column is
                    // on show and the last is not. Scroll it and check that the headings
                    // move with the columns.
                    runner.record("tableShowsItsStart@" + sidebar,
                        page.smokeColumnOnShow("network") && !page.smokeColumnOnShow("traffic"),
                        "first column " + (page.smokeColumnOnShow("network") ? "on show" : "out of view") + ", last column "
                            + (page.smokeColumnOnShow("traffic") ? "on show" : "out of view"));
                    runner._squeezedDrag = false;
                    runner._lineBeforeScroll = page.smokeColumnLineX("rule");
                    page.smokeScrollTable(120);
                }
                runner.tableScrollTimer.start();
                return;
            }
            // The window-wide toolbar above the pages is checked once, not per sidebar width.
            if (runner._narrowWidth === 0 && runner._narrowPage === 0) {
                const globalBar = runner.mainWindow.header.children[0];
                const globalLayout = globalBar ? globalBar.contentItem : null;
                const globalOutside = _controlsOutside(globalLayout);
                runner.record("narrowGlobalBar", globalOutside === "",
                    globalOutside === null ? "not found" : (globalOutside === "" ? "all controls inside" : "cut off:" + globalOutside));
            }
            runner._narrowPage++;
            runner._captureNextNarrow();
        }
    }

    readonly property Timer tableScrollTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: {
            const page = runner.mainWindow.pageStack.currentItem;
            const sidebar = runner.narrowSidebarWidths[runner._narrowWidth];
            const off = page.smokeColumnsAligned();
            const path = Backend.smokeDir + "/narrow-connections-" + sidebar + "-after.png";
            const captured = Backend.captureWindow(path);
            if (runner._squeezedDrag) {
                // Rule stopped at its minimum and Chain took what Rule gave up. The widths on
                // show are the chosen ones from now on, so that the drag is not undone.
                const limits = page.minColumnWidths;
                const rule = page.columnWidth("rule");
                const chain = page.columnWidth("chain");
                runner.record("columnLineMovesWhenSqueezed@" + sidebar,
                    runner._ruleShown > limits.rule && rule === limits.rule
                        && chain === runner._chainShown + runner._ruleShown - rule
                        && ConnectionsView.rule === rule && ConnectionsView.chain === chain
                        && off === "" && captured,
                    "rule " + runner._ruleShown + " -> " + rule + " (at least " + limits.rule + "), chain "
                        + runner._chainShown + " -> " + chain + (off === "" ? "" : ", " + off));
                // The default widths again, for the checks that follow.
                const defaults = page.defaultColumnWidths;
                for (const name in defaults)
                    ConnectionsView.setWidth(name, defaults[name]);
            } else {
                const scrolled = Math.round(page.smokeTableScrollX());
                // On from where the table starts: to the left, or to the right when the page reads from there.
                const lineMoved = (runner._lineBeforeScroll - page.smokeColumnLineX("rule")) * (page.smokeFromTheRight() ? -1 : 1);
                runner.record("connectionsHeaderScrolls@" + sidebar,
                    off === "" && scrolled === 120 && Math.abs(lineMoved - 120) <= 0.5 && captured,
                    "table scrolled " + scrolled + "px from its start, headings moved " + lineMoved.toFixed(1) + "px"
                        + (off === "" ? "" : ", " + off));
                // The scroll bar says where the table is and moves it: the handle is as far
                // along its way from where the table starts as the table is scrolled on from
                // there, and putting it halfway scrolls the table halfway, the headings still
                // over their columns.
                const overflow = page.smokeTableOverflow();
                const shown = page.smokeScrollBarFromStart();
                // The handle lies as far along the bar from the side the table starts from.
                const handle = page.smokeScrollBarHandle();
                const way = handle.barWidth - handle.width;
                const handleAt = page.smokeFromTheRight() ? (1 - shown) * way : shown * way;
                page.smokePutScrollBar(0.5);
                const scrolledTo = page.smokeTableScrollX();
                runner.record("tableScrollBarFollows@" + sidebar,
                    Math.abs(shown - scrolled / overflow) < 0.01 && Math.abs(scrolledTo - overflow / 2) <= 1
                        && page.smokeColumnsAligned() === "" && Math.abs(handle.x - handleAt) <= 1.5,
                    "handle at " + shown.toFixed(3) + " of the table's way, " + Math.round(handle.x) + " px along its way of "
                        + Math.round(way) + " px (" + Math.round(handleAt) + " expected) with " + scrolled + " of " + overflow
                        + "px scrolled; halfway scrolls it to " + Math.round(scrolledTo) + "px");
                page.smokeScrollTable(0);
            }
            runner._narrowPage++;
            runner._captureNextNarrow();
        }
    }

    property bool _squeezedDrag: false
    property int _ruleShown: 0
    property int _chainShown: 0
    property real _lineBeforeScroll: 0

    property int _resizeStep: 0
    property real _lineBefore: 0
    property int _hostBefore: 0
    property bool _follows: false
    property bool _fromStart: false
    property bool _stops: false
    property real _asFar: 0
    property int _ruleAfterDrag: 0
    property int _chainAfterDrag: 0
    property int _hostAfterDrag: 0

    /**
     * Moves the line between Rule and Chain the way dragging it does, through
     * the line itself, which reads the pointer. It must follow the pointer,
     * with Chain taking what Rule gives up and nothing else moving; stop where
     * Rule reaches its minimum; measure from the start of the drag. The widths
     * must be kept across leaving the page, and the line's double-click must
     * give Rule its default width back, taken from Chain. The columns may be
     * squeezed into the window this runs in, so everything is measured from
     * the widths it shows.
     */
    function _startColumnResizeCheck() {
        _resizeStep = 0;
        mainWindow.switchPage("connections");
        columnResizeTimer.start();
    }

    readonly property Timer columnResizeTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: {
            const page = runner.mainWindow.pageStack.currentItem;
            const limits = page.minColumnWidths;
            const defaults = page.defaultColumnWidths;
            // Where the line between Rule and Chain is now, and how far it has moved
            // towards where Rule's text starts: its left, or its right when the page reads from there.
            const line = page.smokeColumnLineX("rule");
            const towardsRule = page.smokeFromTheRight() ? 1 : -1;
            const moved = (runner._lineBefore - line) * (page.smokeFromTheRight() ? -1 : 1);
            // Rule has given `left` pixels to Chain, the line has moved exactly that far, and nothing else has moved.
            const traded = function (left) {
                return ConnectionsView.rule === runner._ruleShown - left
                    && ConnectionsView.chain === runner._chainShown + left
                    && page.columnWidth("host") === runner._hostBefore
                    && Math.abs(moved - left) <= 0.5;
            };
            let off = "";
            if (runner._resizeStep === 0) {
                runner._resizeStep = 1;
                runner._lineBefore = line;
                runner._ruleShown = page.columnWidth("rule");
                runner._chainShown = page.columnWidth("chain");
                runner._hostBefore = page.columnWidth("host");
                // 30 px towards Rule's text.
                page.beginColumnDrag("rule");
                page.smokeDragColumnLine("rule", 30 * towardsRule);
            } else if (runner._resizeStep === 1) {
                runner._resizeStep = 2;
                runner._follows = traded(30);
                // Now 10 px from where the drag began, not 10 more.
                page.smokeDragColumnLine("rule", 10 * towardsRule);
            } else if (runner._resizeStep === 2) {
                runner._resizeStep = 3;
                runner._fromStart = traded(10);
                // 500 px towards Rule's text: as far as Rule can shrink, and no further.
                page.smokeDragColumnLine("rule", 500 * towardsRule);
            } else if (runner._resizeStep === 3) {
                runner._resizeStep = 4;
                runner._asFar = runner._ruleShown - limits.rule;
                runner._stops = traded(runner._asFar);
                page.endColumnDrag();
                off = page.smokeColumnsAligned();
                runner.record("columnLineFollows", runner._follows && runner._fromStart && runner._stops && off === "",
                    "line moved " + moved + "px for a drag of 500px; rule " + ConnectionsView.rule + " (was " + runner._ruleShown
                        + ", at least " + limits.rule + "), chain " + ConnectionsView.chain + " (was " + runner._chainShown
                        + "), host " + page.columnWidth("host") + " (was " + runner._hostBefore + ")"
                        + (off === "" ? "" : ", " + off));
                runner._ruleAfterDrag = ConnectionsView.rule;
                runner._chainAfterDrag = ConnectionsView.chain;
                runner._hostAfterDrag = page.columnWidth("host");
                // Leave the page and come back.
                runner.mainWindow.switchPage("logs");
                runner.mainWindow.switchPage("connections");
            } else if (runner._resizeStep === 4) {
                runner._resizeStep = 5;
                runner.record("columnResizeKept",
                    ConnectionsView.rule === runner._ruleAfterDrag && ConnectionsView.chain === runner._chainAfterDrag
                        && page.columnWidth("host") === runner._hostAfterDrag,
                    "rule " + ConnectionsView.rule + " (was " + runner._ruleAfterDrag + "), chain " + ConnectionsView.chain
                        + " (was " + runner._chainAfterDrag + "), host " + page.columnWidth("host") + " (was " + runner._hostAfterDrag + ")");
                // What double-clicking the line does.
                page.resetColumnLine("rule");
            } else {
                off = page.smokeColumnsAligned();
                // Rule has its default width back; Chain gave what that took; the line is where that puts it.
                const taken = Math.max(0, defaults.rule - runner._ruleAfterDrag);
                const back = ConnectionsView.rule === defaults.rule
                    && ConnectionsView.chain === runner._chainAfterDrag - taken
                    && Math.abs(line - (runner._lineBefore - towardsRule * (defaults.rule - runner._ruleShown))) <= 0.5;
                runner.record("columnResizeReset", back && off === "",
                    "rule " + ConnectionsView.rule + " (default " + defaults.rule + "), chain " + ConnectionsView.chain
                        + " (was " + runner._chainAfterDrag + "), line " + (line - runner._lineBefore).toFixed(1) + "px from where it was"
                        + (off === "" ? "" : ", " + off));
                runner._startViewSettings();
                return;
            }
            runner.columnResizeTimer.start();
        }
    }

    property int _viewSettingsStep: 0

    /**
     * Chooses a sort order and a column count on Proxies, leaves the page and
     * comes back: both must still be in effect, and five columns of node cards
     * must show at the default window size. Then, back on "Automatic", a wide
     * window must get as many columns as the selector offers at most.
     */
    function _startViewSettings() {
        _viewSettingsStep = 0;
        mainWindow.switchPage("proxies");
        viewSettingsTimer.start();
    }

    readonly property Timer viewSettingsTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: {
            const page = runner.mainWindow.pageStack.currentItem;
            if (runner._viewSettingsStep === 0) {
                runner._viewSettingsStep = 1;
                page.sortMode = "name";
                page.columnSetting = 5;
                runner.mainWindow.switchPage("connections");
                runner.viewSettingsTimer.start();
                return;
            }
            if (runner._viewSettingsStep === 1) {
                runner._viewSettingsStep = 2;
                runner.mainWindow.switchPage("proxies");
                runner.viewSettingsTimer.start();
                return;
            }
            if (runner._viewSettingsStep === 2) {
                runner._viewSettingsStep = 3;
                const kept = page.sortMode === "name" && page.columnSetting === 5 && page.effectiveColumns === 5;
                const path = Backend.smokeDir + "/proxies-5-columns.png";
                runner.record("proxiesViewSettingsKept", kept && Backend.captureWindow(path),
                    "sort=" + page.sortMode + " columns=" + page.columnSetting + " effective=" + page.effectiveColumns);
                // Five columns make the cards narrow, so the longest name does not fit its
                // card. The self-test has no pointer: `smokeHovered` stands in for it.
                runner._longCard = page.smokeNodeCard("Proxy", runner._longestNodeName());
                runner._shortCard = page.smokeNodeCard("Proxy", "Tokyo 01");
                const longLabel = runner._longCard ? runner._longCard.nameLabel : null;
                runner._longNameIdle = Boolean(longLabel) && longLabel.overflows && longLabel.shift === 0;
                runner._longShiftFirst = -1;
                if (runner._longCard)
                    runner._longCard.smokeHovered = true;
                if (runner._shortCard)
                    runner._shortCard.smokeHovered = true;
                runner.longNameTimer.start();
                return;
            }
            const automatic = page.columnSetting === 0 && page.effectiveColumns === page.maxColumns;
            const automaticPath = Backend.smokeDir + "/proxies-automatic-wide.png";
            runner.record("automaticColumnsReachMax", automatic && Backend.captureWindow(automaticPath),
                "columns=" + page.effectiveColumns + " of " + page.maxColumns + " at window width " + runner.mainWindow.width);
            runner.mainWindow.width = runner._sizeBeforeNarrow.width;
            runner.mainWindow.height = runner._sizeBeforeNarrow.height;
            _startPopoverCapture();
        }
    }

    property var _longCard: null
    property var _shortCard: null
    property bool _longNameIdle: false
    property real _longShiftFirst: -1

    /** The node of the `Proxy` group with the longest name: the one a card cannot hold in five columns. */
    function _longestNodeName(): string {
        const group = _findGroup("Proxy");
        let longest = "";
        const members = (group && group.members) ? group.members : [];
        // A member of the store is a reference; its name is had the way the cards get theirs.
        for (let i = 0; i < members.length; ++i) {
            const member = ProxyStore.resolveMember(members[i]);
            if (!member || member.kind !== "node")
                continue;
            const name = String(member.name || "");
            if (name.length > longest.length)
                longest = name;
        }
        return longest;
    }

    /** The first reading of how far the long name has scrolled: long enough for it to have left its place. */
    readonly property Timer longNameTimer: Timer {
        interval: 1100
        repeat: false
        onTriggered: {
            const longLabel = runner._longCard ? runner._longCard.nameLabel : null;
            runner._longShiftFirst = longLabel ? longLabel.shift : -1;
            runner.longNameFurtherTimer.start();
        }
    }

    /** The second reading, a second later: a scrolling name has gone further by then. */
    readonly property Timer longNameFurtherTimer: Timer {
        interval: 1000
        repeat: false
        onTriggered: {
            const longLabel = runner._longCard ? runner._longCard.nameLabel : null;
            const shortLabel = runner._shortCard ? runner._shortCard.nameLabel : null;
            const first = runner._longShiftFirst;
            const second = longLabel ? longLabel.shift : -1;
            runner.record("longNameScrollsOnHover", runner._longNameIdle && first > 0 && second > first + 2,
                runner._longestNodeName() + ": " + (runner._longNameIdle ? "cut short at rest" : (longLabel ? "not cut short at rest" : "no card on the page"))
                + ", " + (first >= 0 ? first.toFixed(0) + " px into its scroll after a second with the pointer on the card, "
                    + second.toFixed(0) + " px after two" : "no shift to read"));
            runner.record("shortNameStaysOnHover", Boolean(shortLabel) && !shortLabel.overflows && shortLabel.shift === 0,
                "Tokyo 01: " + (shortLabel ? (shortLabel.overflows ? "cut short" : "fits its card") + ", shift " + shortLabel.shift : "no card on the page"));
            if (runner._longCard)
                runner._longCard.smokeHovered = false;
            if (runner._shortCard)
                runner._shortCard.smokeHovered = false;
            runner.longNameBackTimer.start();
        }
    }

    /** Long enough for a name that scrolled to be back in its place. */
    readonly property Timer longNameBackTimer: Timer {
        interval: 400
        repeat: false
        onTriggered: {
            const page = runner.mainWindow.pageStack.currentItem;
            const longLabel = runner._longCard ? runner._longCard.nameLabel : null;
            const back = Boolean(longLabel) && longLabel.shift === 0;
            runner.record("longNameBackOnLeave", back,
                runner._longestNodeName() + ": " + (longLabel ? (back ? "back in place" : "still " + longLabel.shift.toFixed(0) + " px out of place") : "no card on the page"));
            runner._longCard = null;
            runner._shortCard = null;
            page.columnSetting = 0;
            // Wide enough for five columns whatever the sidebar takes.
            runner.mainWindow.width = runner.mainWindow.sidebarWidth + 1220;
            runner.viewSettingsTimer.start();
        }
    }

    /** Captures the traffic popover the sidebar footer opens, which carries the IP details. */
    function _startPopoverCapture() {
        mainWindow.globalDrawer.footer.smokeOpenPopover();
        popoverCaptureTimer.start();
    }

    readonly property Timer popoverCaptureTimer: Timer {
        interval: 350
        repeat: false
        onTriggered: {
            const footer = runner.mainWindow.globalDrawer.footer;
            const path = Backend.smokeDir + "/popover-traffic.png";
            const opened = footer.smokeIsPopoverOpen();
            runner.record("popover:traffic", opened && Backend.captureWindow(path), path);
            // It opens beside the sidebar, a small gap from it, at the side the
            // sidebar leaves free, and inside the window.
            const place = footer.smokePopoverPlace();
            const gap = runner.fromTheRight ? place.footerLeft - (place.x + place.width) : place.x - place.footerRight;
            const inside = place.x >= place.margin - 0.5 && place.x + place.width <= place.windowWidth - place.margin + 0.5;
            runner.record("popoverBesideSidebar", opened && Math.abs(gap - place.gap) <= 1 && inside,
                (runner.fromTheRight ? "at the left of the sidebar" : "at the right of the sidebar") + ", x " + Math.round(place.x) + ".."
                + Math.round(place.x + place.width) + " of " + place.windowWidth + ", " + (gap - place.gap).toFixed(1) + " px from the gap of "
                + place.gap + " px" + (inside ? "" : ", outside the window's margins"));
            footer.smokeClosePopover();
            runner._dialogIndex = 0;
            runner._captureNextDialog();
        }
    }

    /** "" when every visible control of a layout lies inside it, what lies outside otherwise, null without a layout. */
    function _controlsOutside(layout) {
        if (!layout)
            return null;
        let report = "";
        for (let i = 0; i < layout.children.length; ++i) {
            const child = layout.children[i];
            if (!child.visible)
                continue;
            if (child.x + child.width > layout.width + 0.5)
                report += " one ending at x=" + Math.round(child.x + child.width);
            else if (child.y + child.height > layout.height + 0.5)
                report += " one ending at y=" + Math.round(child.y + child.height);
            // What a group that wraps its controls holds may stick out of the group.
            else if (child instanceof Flow)
                report += _controlsOutside(child);
        }
        return report;
    }

    /** The pages whose second-level dialog is captured as well. */
    readonly property var dialogs: ["profiles", "settings"]
    property int _dialogIndex: 0

    function _captureNextDialog() {
        if (_dialogIndex >= dialogs.length) {
            _captureServiceDialog();
            return;
        }
        mainWindow.switchPage(dialogs[_dialogIndex]);
        dialogOpenTimer.start();
    }

    /**
     * The Privileged Service dialog, opened the way the Settings page opens it.
     * The service is not this application's, so the dialog has to say where it
     * comes from and to link to its release; and all of that has to be on show
     * inside the window, at the window's usual size and at its smallest one.
     */
    function _captureServiceDialog() {
        Notice.requestService("settings");
        serviceDialogTimer.start();
    }

    /**
     * What is wrong with the footer of a dialog as its state tells it: each of
     * the dialog's own buttons, by the keys in `names`, has to be in the row
     * of the Close and before it (after it where the application reads from
     * the right), whole inside the dialog and over no other button.
     */
    function _footerProblems(state, names) {
        const problems = [];
        const footer = state.footer;
        if (!footer || !footer.close) {
            problems.push("no Close in the footer");
            return problems;
        }
        const close = footer.close;
        const own = footer.own || [];
        if (own.length !== names.length)
            problems.push(own.length + " buttons of the dialog's own in the footer where " + names.length + " were expected");
        let before = null;
        for (let i = 0; i < names.length && i < own.length; i++) {
            const wanted = I18n.t(names[i]);
            const button = own[i];
            if (!button) {
                problems.push("no \"" + wanted + "\" in the footer");
                continue;
            }
            if (button.text !== wanted)
                problems.push("the footer offers \"" + button.text + "\" where \"" + wanted + "\" was expected");
            if (Math.abs(button.y + button.height / 2 - (close.y + close.height / 2)) > 1)
                problems.push("\"" + wanted + "\" is not in the row of the Close: y " + Math.round(button.y) + ".."
                    + Math.round(button.y + button.height) + " against " + Math.round(close.y) + ".." + Math.round(close.y + close.height));
            if (button.x < -0.5 || button.x + button.width > footer.width + 0.5)
                problems.push("\"" + wanted + "\" lies outside the dialog: x " + Math.round(button.x) + ".."
                    + Math.round(button.x + button.width) + " of " + Math.round(footer.width));
            // Reading on from the Close: a button ends where it begins (from the left) or begins where it ends.
            const beforeClose = runner.fromTheRight ? button.x >= close.x + close.width - 0.5
                : button.x + button.width <= close.x + 0.5;
            if (!beforeClose)
                problems.push("\"" + wanted + "\" is not beside the Close: x " + Math.round(button.x) + ".."
                    + Math.round(button.x + button.width) + " against " + Math.round(close.x) + ".." + Math.round(close.x + close.width));
            if (before && (runner.fromTheRight ? before.x < button.x + button.width - 0.5 : before.x + before.width > button.x + 0.5))
                problems.push("\"" + wanted + "\" lies over the button before it");
            before = button;
        }
        return problems;
    }

    /** What is wrong with the dialog as `shown` describes it; nothing when all is well. */
    function _serviceDialogProblems(shown) {
        const expected = Backend.serviceReleaseUrl();
        // The four things to do about the service are the footer's, beside the Close.
        const problems = runner._footerProblems(shown,
            ["kde.m4.serviceInstall", "kde.m4.serviceReinstall", "kde.m4.serviceRepair", "kde.m4.serviceUninstall"]);
        if (!shown.open)
            problems.push("closed");
        if (!shown.noteShown)
            problems.push("the note is not on show");
        if (shown.source.indexOf("Clash Verge Rev") < 0)
            problems.push("does not say whose service it is");
        const link = "<a href=\"" + expected + "\">" + expected + "</a>";
        if (shown.url !== expected || shown.source.indexOf(link) < 0)
            problems.push("does not link the release page " + expected);
        if (shown.noteBottom > shown.contentHeight + 0.5)
            problems.push("the note ends below what the dialog shows (" + Math.round(shown.noteBottom) + " of "
                + Math.round(shown.contentHeight) + " px)");
        if (shown.left < -0.5 || shown.top < -0.5 || shown.left + shown.width > mainWindow.width + 0.5
            || shown.top + shown.height > mainWindow.height + 0.5)
            problems.push("lies outside the " + Math.round(mainWindow.width) + "x" + Math.round(mainWindow.height) + " window: "
                + Math.round(shown.width) + "x" + Math.round(shown.height) + " at " + Math.round(shown.left) + "," + Math.round(shown.top));
        return problems;
    }

    property size _sizeBeforeServiceDialog

    readonly property Timer serviceDialogTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: {
            const shown = mainWindow.smokeServiceSource();
            const captured = Backend.captureWindow(Backend.smokeDir + "/dialog-service.png");
            const problems = runner._serviceDialogProblems(shown);
            runner.record("dialog:service", problems.length === 0 && captured,
                (problems.length === 0 ? "open, all of it on show" : problems.join("; ")) + "; link " + shown.url);
            mainWindow.smokeCloseServiceDialog();
            // The same once more in the smallest window.
            runner._sizeBeforeServiceDialog = Qt.size(mainWindow.width, mainWindow.height);
            mainWindow.width = mainWindow.minSafeWidth;
            mainWindow.height = mainWindow.minSafeHeight;
            serviceDialogSmallTimer.start();
        }
    }

    readonly property Timer serviceDialogSmallTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: {
            Notice.requestService("settings");
            serviceDialogSmallShotTimer.start();
        }
    }

    readonly property Timer serviceDialogSmallShotTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: {
            const shown = mainWindow.smokeServiceSource();
            const captured = Backend.captureWindow(Backend.smokeDir + "/dialog-service-small.png");
            const problems = runner._serviceDialogProblems(shown);
            runner.record("dialog:service@small", problems.length === 0 && captured,
                (problems.length === 0 ? "all of it on show" : problems.join("; "))
                    + ": " + Math.round(shown.width) + "x" + Math.round(shown.height) + " at "
                    + Math.round(shown.left) + "," + Math.round(shown.top)
                    + " in a " + Math.round(mainWindow.width) + "x" + Math.round(mainWindow.height) + " window");
            mainWindow.smokeCloseServiceDialog();
            mainWindow.width = runner._sizeBeforeServiceDialog.width;
            mainWindow.height = runner._sizeBeforeServiceDialog.height;
            runner._startCvrImportCheck();
        }
    }

    readonly property Timer dialogOpenTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: {
            const page = mainWindow.pageStack.currentItem;
            if (page && page.smokeOpenDialog)
                page.smokeOpenDialog();
            dialogShotTimer.start();
        }
    }

    readonly property Timer dialogShotTimer: Timer {
        interval: 350
        repeat: false
        onTriggered: {
            const pageId = runner.dialogs[runner._dialogIndex];
            const page = mainWindow.pageStack.currentItem;
            const path = Backend.smokeDir + "/dialog-" + pageId + ".png";
            const opened = Boolean(page && page.smokeIsDialogOpen && page.smokeIsDialogOpen());
            const captured = Backend.captureWindow(path);
            runner.record("dialog:" + pageId, opened && captured, path);
            if (pageId === "settings" && page && opened) {
                // The page as it lies in a window of the usual size (the run
                // with a restored geometry has a narrower one).
                runner._checkSettingsLayout(page, mainWindow.width >= mainWindow.defaultWidth ? 2 : undefined);
                runner._checkTunDialog(page);
                // Then the dialog is saved as it comes, as OK does: nothing
                // the core runs with may change, the stack above all.
                page.smokeTunDialogAccept();
                tunDialogSavedTimer.start();
                return;
            }
            if (page && page.smokeCloseDialog)
                page.smokeCloseDialog();
            runner._dialogIndex++;
            runner._captureNextDialog();
        }
    }

    /**
     * The TUN section the core reports, setting by setting: the stack in lower
     * case, lists joined, and what the section leaves out as the dialog shows
     * it (the core leaves out what is false or empty).
     */
    function _tunOfCore() {
        const tun = (ClashStore.baseConfig && ClashStore.baseConfig.tun) ? ClashStore.baseConfig.tun : {};
        return {
            "stack": String(tun.stack ? tun.stack : "mips").toLowerCase(),
            "device": String(tun.device ? tun.device : "Mihomo"),
            "autoRoute": Boolean(tun.autoRoute),
            "autoRedirect": Boolean(tun.autoRedirect),
            "autoDetectInterface": Boolean(tun.autoDetectInterface !== undefined ? tun.autoDetectInterface : true),
            "strictRoute": Boolean(tun.strictRoute),
            "dnsMode": String(tun.dnsMode ? tun.dnsMode : ""),
            "dnsHijack": (tun.dnsHijack && typeof tun.dnsHijack.length === "number" && tun.dnsHijack.length > 0)
                ? tun.dnsHijack.join(",") : "any:53",
            "routeExcludeAddress": (tun.routeExcludeAddress && typeof tun.routeExcludeAddress.length === "number")
                ? tun.routeExcludeAddress.join(",") : ""
        };
    }

    property var _tunBefore: ({})

    readonly property Timer tunDialogSavedTimer: Timer {
        interval: 1500
        repeat: false
        onTriggered: {
            const page = mainWindow.pageStack.currentItem;
            const after = runner._tunOfCore();
            const problems = [];
            if (page && page.smokeIsDialogOpen && page.smokeIsDialogOpen())
                problems.push("the dialog is still open");
            const keys = Object.keys(runner._tunBefore);
            for (let i = 0; i < keys.length; ++i) {
                if (String(after[keys[i]]) !== String(runner._tunBefore[keys[i]]))
                    problems.push(keys[i] + " was " + runner._tunBefore[keys[i]] + " and is " + after[keys[i]]);
            }
            // The MTU is not compared: the dialog shows 1500 where the section
            // has none, and so writes one, as Clash Verge Rev's does.
            runner.record("tunDialogSavesAsItComes", problems.length === 0,
                problems.length === 0 ? "the core still runs with " + after.stack : problems.join("; "));
            // The same dialog in the smallest window, where it is taller than what it shows.
            runner._sizeBeforeTunDialog = Qt.size(mainWindow.width, mainWindow.height);
            mainWindow.width = mainWindow.minSafeWidth;
            mainWindow.height = mainWindow.minSafeHeight;
            tunDialogSmallTimer.start();
        }
    }

    property size _sizeBeforeTunDialog

    readonly property Timer tunDialogSmallTimer: Timer {
        interval: 300
        repeat: false
        onTriggered: {
            const page = mainWindow.pageStack.currentItem;
            if (page && page.smokeOpenDialog)
                page.smokeOpenDialog();
            tunDialogSmallShotTimer.start();
        }
    }

    readonly property Timer tunDialogSmallShotTimer: Timer {
        interval: 350
        repeat: false
        onTriggered: {
            const page = mainWindow.pageStack.currentItem;
            const shown = page ? page.smokeTunDialogState() : null;
            const captured = Backend.captureWindow(Backend.smokeDir + "/dialog-settings-small.png");
            const problems = runner._dialogInsideProblems(shown);
            // In the smallest window the rows come one under the other.
            if (shown) {
                const columns = shown.columnGeometry;
                if (shown.columns !== 1 || columns[1][1] < columns[0][1] + columns[0][3] - 1)
                    problems.push("the rows do not lie one under the other: " + JSON.stringify(columns));
            }
            // The page itself in the smallest window.
            if (page && page.smokeLayout)
                runner._checkSettingsLayout(page, 1);
            runner.record("dialog:settings@small", problems.length === 0 && captured,
                (problems.length === 0 ? "inside the window" : problems.join("; "))
                + ": " + (shown ? Math.round(shown.width) + "x" + Math.round(shown.height) + " showing "
                    + Math.round(shown.contentHeight) + " of " + Math.round(shown.lastRowBottom) + " px" : "closed"));
            if (page && page.smokeCloseDialog)
                page.smokeCloseDialog();
            mainWindow.width = runner._sizeBeforeTunDialog.width;
            mainWindow.height = runner._sizeBeforeTunDialog.height;
            runner._checkDnsEditor(page).then(function () {
                return runner._checkSourceDialogs(page);
            }).then(function () {
                runner._dialogIndex++;
                runner._captureNextDialog();
            });
        }
    }

    /**
     * How the Settings page lies: in a window of the usual size its cards are
     * in two columns, System and Core at the left and Application and
     * Status & About at the right, both starting at the same height; in the
     * smallest window they come one under the other, in that order. The rows
     * are what they should be, with their icons: the Core and the GeoData are
     * rows of their own, and the core's folder has none. `columns` is what a
     * run expects, 2 or 1; a run in a window of another size leaves it out and
     * gets what the page's own rule says for that width.
     */
    function _checkSettingsLayout(page, expected) {
        const layout = page.smokeLayout();
        const columns = (expected === 2 || expected === 1) ? expected : (page.twoColumns ? 2 : 1);
        const problems = [];
        const left = layout.left;
        const right = layout.right;
        const headers = function (cards) {
            return cards.map(function (card) { return card.header; }).join("|");
        };
        const names = [I18n.t("kde.settings.systemSection"), I18n.t("kde.settings.clashSection"),
            I18n.t("kde.settings.appSection"), I18n.t("kde.settings.statusSection")];
        if (layout.columns !== columns)
            problems.push(columns + " columns expected, the page has " + layout.columns + " at " + Math.round(layout.width) + " px");
        if (headers(left) !== names[0] + "|" + names[1])
            problems.push("the left column holds " + headers(left));
        if (headers(right) !== names[2] + "|" + names[3])
            problems.push("the right column holds " + headers(right));
        const rows = function (cards) {
            return cards.reduce(function (all, card) { return all.concat(card.rows); }, []);
        };
        const all = rows(left).concat(rows(right));
        const has = function (name) { return all.indexOf(I18n.t(name)) >= 0; };
        // In two columns the columns lie beside each other, the second after the
        // first: at its right, or at its left where the application reads from
        // there. From one edge of the cards to the other (as wide as the content
        // is: the page without the vertical scroll bar, where one shows), and
        // starting at one height; in one column, the second lies under the first.
        const lp = layout.leftPlace;
        const rp = layout.rightPlace;
        if (columns === 2) {
            const beside = runner.fromTheRight
                ? rp[0] + rp[2] <= lp[0] + 1 && rp[0] >= 0 && lp[0] + lp[2] <= layout.cardsWidth + 1
                : rp[0] >= lp[0] + lp[2] && lp[0] >= 0 && rp[0] + rp[2] <= layout.cardsWidth + 1;
            if (!(beside && Math.abs(lp[1] - rp[1]) <= 1 && Math.abs(lp[2] - rp[2]) <= 1))
                problems.push("the columns lie at " + lp.join(",") + " and " + rp.join(",") + " in " + Math.round(layout.cardsWidth) + " px of cards (" + Math.round(layout.width) + " of page)");
        } else if (!(rp[1] >= left[left.length - 1].top && rp[0] === lp[0])) {
            problems.push("the columns do not lie one under the other: " + lp.join(",") + " and " + rp.join(","));
        }
        // The rows the page must and must not have.
        for (const name of ["kde.settings.coreConfig", "kde.settings.geoData", "kde.settings.openConfiguration", "kde.settings.openLogs"]) {
            if (!has(name))
                problems.push("no row " + name);
        }
        const clash = left[1] ? left[1].rows : [];
        if (clash.indexOf(I18n.t("kde.settings.coreConfig")) > clash.indexOf(I18n.t("kde.settings.geoData")))
            problems.push("GeoData comes before Core");
        const status = right[1] ? right[1].rows : [];
        const statusWanted = [I18n.t("kde.settings.coreVersion"), I18n.t("kde.settings.runningMode"), I18n.t("kde.settings.listenAddress"),
            I18n.t("kde.settings.uptime"), I18n.t("kde.settings.rulesLoaded"), I18n.t("kde.settings.appVersion"),
            I18n.t("kde.settings.restartCore"), I18n.t("kde.settings.restartApp"), I18n.t("kde.settings.openConfiguration"),
            I18n.t("kde.settings.openLogs"), I18n.t("kde.settings.exportDiag"), I18n.t("kde.settings.quitApp")];
        if (status.join("\n") !== statusWanted.join("\n"))
            problems.push("Status & About has " + status.length + " rows: " + status.join(", "));
        // The icons of the rows the user asked about.
        const icon = function (name) {
            const wanted = I18n.t(name) + "=";
            const found = layout.icons.filter(function (entry) { return entry.indexOf(wanted) === 0; });
            return found.length > 0 ? found[0].slice(wanted.length) : "none";
        };
        const wantedIcons = {
            "kde.settings.dnsConfig": "editor",
            "kde.settings.externalCtrlConfig": "external-link-symbolic",
            "kde.settings.portsConfig": "network-modem",
            "kde.settings.coreConfig": "application-x-executable",
            "kde.settings.geoData": "globe"
        };
        const icons = [];
        for (const name in wantedIcons) {
            if (icon(name) !== wantedIcons[name])
                problems.push(name + " has the icon " + icon(name));
            icons.push(icon(name));
        }
        if (layout.cut.length > 0)
            problems.push("text cut off in " + layout.cut.join(", "));
        const columnsWord = columns === 2 ? "two columns" : "one column";
        const name = expected === 2 ? "settingsTwoColumns" : (expected === 1 ? "settingsOneColumn" : "settingsColumns");
        runner.record(name, problems.length === 0,
            (problems.length === 0 ? columnsWord + ", the cards and rows as wanted, " + Math.round(layout.width) + " px of page"
                : columnsWord + ": " + problems.join("; ")));
        if (columns === 2 && problems.length === 0)
            runner._settingsIcons = icons.join(" ");
    }

    /**
     * The Core dialog and the GeoData dialog, opened the way the Settings page
     * opens them: each lies inside the window, says where what it handles is
     * downloaded from, with the address in it, and offers its own button in
     * the footer beside the Close, and not the other's.
     */
    function _checkSourceDialogs(page) {
        const core = page.smokeCoreDialog();
        const geo = page.smokeGeoDataDialog();
        const corePath = Backend.smokeDir + "/dialog-core.png";
        const geoPath = Backend.smokeDir + "/dialog-geodata.png";
        const check = function (state, title, url, offered, notOffered) {
            const problems = runner._dialogInsideProblems(state).concat(runner._footerProblems(state, [offered]));
            if (state.title !== I18n.t(title))
                problems.push("the title is " + state.title);
            if (state.url !== url)
                problems.push("names " + state.url);
            if (state.source.indexOf(url) < 0)
                problems.push("does not name " + url);
            if (!state.noteShown || state.noteBottom > state.contentHeight + 0.5)
                problems.push("the note is not on show");
            const buttons = state.buttons.join(" ; ");
            if (buttons.indexOf(I18n.t(offered)) < 0)
                problems.push("offers no \"" + I18n.t(offered) + "\": " + buttons);
            if (buttons.indexOf(I18n.t(notOffered)) >= 0)
                problems.push("still offers \"" + I18n.t(notOffered) + "\"");
            return { "problems": problems, "buttons": buttons };
        };
        core.loadAndOpen();
        return runner._editorWait().then(function () {
            const result = check(core.smokeState(), "kde.settings.coreConfig", "https://github.com/MetaCubeX/mihomo/releases", "kde.core.upgrade", "kde.core.updateGeo");
            runner.record("dialog:core", result.problems.length === 0 && Backend.captureWindow(corePath),
                (result.problems.length === 0 ? "open, its note and " + result.buttons : result.problems.join("; ")) + " | " + corePath);
            // "Upgrade core" asks the release first. Only when it has a newer core does the
            // folder of the installed core open in the system's file browser, and the upgrade
            // starts after that. The release is not asked here and no browser is opened: both
            // are replaced by stand-ins.
            const calls = [];
            const openFolder = core.openFolder;
            const startUpgrade = core.startUpgrade;
            const folderProblems = [];
            try {
                core.openFolder = function () { calls.push("folder"); };
                core.startUpgrade = function () { calls.push("upgrade"); };
                core.afterCheck({ "upToDate": true });
                if (calls.length !== 0)
                    folderProblems.push("a core that is up to date made " + calls.join(","));
                if (core.statusMsg !== I18n.t("kde.core.upToDate"))
                    folderProblems.push("does not say the core is up to date: " + core.statusMsg);
                core.afterCheck({ "upToDate": false, "path": "/usr/lib64/clash-kde/verge-mihomo" });
                if (calls.join(",") !== "folder,upgrade")
                    folderProblems.push("a newer core made " + calls.join(",") + " instead of folder,upgrade");
                if (core.busy)
                    folderProblems.push("left the dialog busy");
            } finally {
                core.openFolder = openFolder;
                core.startUpgrade = startUpgrade;
            }
            runner.record("dialog:coreFolder", folderProblems.length === 0,
                (folderProblems.length === 0 ? "the folder first and the upgrade after it, nothing for a core that is up to date" : folderProblems.join("; ")));
            core.close();
            geo.loadAndOpen();
            return runner._editorWait();
        }).then(function () {
            const result = check(geo.smokeState(), "kde.settings.geoData", "https://github.com/MetaCubeX/meta-rules-dat/releases/latest", "kde.core.updateGeo", "kde.core.upgrade");
            runner.record("dialog:geodata", result.problems.length === 0 && Backend.captureWindow(geoPath),
                (result.problems.length === 0 ? "open, its note and " + result.buttons : result.problems.join("; ")) + " | " + geoPath);
            geo.close();
        }).catch(function (err) {
            runner.record("dialog:core", false, "the check stopped: " + (err && err.message ? String(err.message) : JSON.stringify(err)).slice(0, 300));
        });
    }

    /**
     * The DNS overwrite is edited in the editor the Profiles page edits files
     * with: the overwrite's switch above it and the file's text in it. Save
     * writes what is typed when the core takes it, and with the overwrite on
     * puts the file in force. What the core refuses stays out of the file,
     * which is as it was, and the editor stays open on it with the reason.
     * For a subscription with DNS settings of its own the overwrite is switched
     * on only after the question about it is answered so. "Open in External
     * Editor" hands over the DNS file once nothing typed here is unsaved, and
     * what the other program saves is shown on return.
     */
    function _checkDnsEditor(page) {
        const editor = page && page.smokeDnsEditor ? page.smokeDnsEditor() : null;
        if (!editor)
            return Promise.resolve();
        const problems = [];
        const path = Backend.smokeDir + "/dialog-dns.png";
        let before = "";
        let typed = "";
        let how = "";
        let saving = null;
        let elsewhere = "";
        return Api.getDnsConfigContent().then(function (content) {
            before = typeof content === "string" ? content : "";
            editor.openDnsConfig();
            return runner._editorWait();
        }).then(function () {
            const state = editor.smokeDnsState();
            if (state.document !== "dns")
                problems.push("it is not the DNS file that is open");
            if (state.title !== I18n.t("kde.settings.dnsConfig"))
                problems.push("the title is " + state.title);
            if (!state.switchOnShow)
                problems.push("the overwrite has no switch");
            if (!state.openElsewhere)
                problems.push("it has no \"Open in External Editor\"");
            if (state.hint.length === 0)
                problems.push("it says nothing about the file");
            if (state.text !== before)
                problems.push("the editor does not show the file");
            runner.record("dnsEditorOpens", problems.length === 0 && state.open,
                (problems.length === 0 ? "the file under its switch, in the shared editor" : problems.join("; ")));
            runner.record("dialog:dns", state.open && Backend.captureWindow(path), path);
            // "Open in External Editor" hands the DNS file, not a profile's, to the
            // other program, and not while something typed here is unsaved. The
            // call that starts that program is replaced by a stand-in.
            editor.smokeUseHandOver(function () {
                runner._handedOver = editor.smokeDocument();
                return Promise.resolve();
            });
            editor.smokeType(before + "# typed here, not saved\n");
            return editor.openElsewhere().then(function (handed) {
                const waiting = editor.smokeDnsState();
                runner.record("dnsEditorHandOverWaits", handed === false && waiting.severity === "warning"
                    && waiting.message === I18n.t("kde.profiles.openElsewhereFirst") && !waiting.handedOver,
                    (handed ? "handed over" : "not handed over")
                    + (waiting.severity === "warning" ? ", told to save first" : ", no word about saving first"));
                // The other program saves to the file; the window is active again.
                elsewhere = before.replace("enable: true", "enable: false");
                return Api.saveDnsConfigFile(elsewhere, false).then(function () {
                    editor.showText(before);
                    return editor.openElsewhere();
                });
            }).then(function (handed) {
                const which = runner._handedOver;
                return editor.smokeSavedElsewhere().then(function (text) {
                    editor.smokeUseHandOver(null);
                    runner.record("dnsEditorHandOver", handed === true && Boolean(which) && which.document === "dns" && text === elsewhere,
                        (handed ? "handed over" : "not handed over") + " as " + (which ? which.document : "nothing")
                        + (text === elsewhere ? ", the file as the other program saved it on show" : ", the editor still shows what it had"));
                    // Back as it was: the file, and the editor on it.
                    return Api.saveDnsConfigFile(before, false).then(function () {
                        editor.smokeOpenDnsWith(before, false);
                    });
                });
            }).then(function () {
                // A list where a mapping has to be: refused before anything is written.
                editor.smokeType("- 1.1.1.1\n");
                return editor.smokeSave();
            });
        }).then(function (result) {
            how = String(result);
            return Api.getDnsConfigContent();
        }).then(function (content) {
            const kept = content === before;
            const shown = editor.smokeDnsState();
            const reason = shown.open && shown.severity === "error" && shown.message.length > 0;
            runner.record("dnsEditorRefuses", how === "refused" && kept && reason,
                how + (kept ? ", file as before" : ", file changed") + (reason ? ", the reason on show: " + shown.message.slice(0, 60) : ", no reason on show"));
            // What the core takes is written as typed, with the overwrite's switch.
            typed = before.replace("prefer-h3: false", "prefer-h3: true");
            editor.smokeType(typed);
            return editor.smokeSave();
        }).then(function (result) {
            how = String(result);
            return Api.getDnsConfigContent();
        }).then(function (content) {
            const saved = content === typed && how === "saved";
            runner.record("dnsEditorSaves", saved, how + (content === typed ? ", the file as typed" : ", the file is not as typed"));
            // With the overwrite on, the file takes the place of the profile's DNS section.
            editor.smokeOpenDnsWith(typed, true);
            return editor.smokeSave();
        }).then(function (result) {
            how = String(result);
            // The configuration is told of the switch a moment after the call returns.
            return runner._editorWait();
        }).then(function () {
            return Api.getRuntimeYaml();
        }).then(function (yaml) {
            const text = typeof yaml === "string" ? yaml : "";
            const on = editor.overwriteEnabled();
            const line = text.indexOf("prefer-h3: true") >= 0;
            runner.record("dnsEditorApplies", how === "saved" && on && line,
                how + ", the overwrite " + (on ? "on" : "off") + " for the profile, its line in the running configuration: " + line);
            // Back as it was: the overwrite off, the file as before.
            editor.smokeOpenDnsWith(before, false);
            return editor.smokeSave();
        }).then(function (result) {
            how = String(result);
            return runner._editorWait();
        }).then(function () {
            return Api.getDnsConfigContent();
        }).then(function (content) {
            const off = !editor.overwriteEnabled();
            const back = how === "saved" && off && content === before;
            runner.record("dnsEditorRestores", back,
                how + (content === before ? ", the file as before" : ", the file is not as before")
                + (off ? ", the overwrite off" : ", the overwrite still on"));
            // A subscription with DNS settings of its own is not overridden before
            // its user has answered the question about it.
            const own = "dns:\n  nameserver-policy:\n    '+.example.com': 1.1.1.1\nproxies: []\nproxy-groups: []\nrules:\n  - MATCH,DIRECT\n";
            return ProfilesStore.createItem({
                "type": "local",
                "name": "Smoke DNS Profile",
                "desc": "Generated during the DNS smoke check"
            }, own);
        }).then(function () {
            const item = ProfilesStore.selectableItems.find(function (p) {
                return p && p.name === "Smoke DNS Profile";
            });
            const uid = item ? String(item.uid) : "";
            runner.record("dnsProfileCreated", uid.length > 0, uid ? ("uid=" + uid) : "missing");
            if (!uid)
                return Promise.reject("no profile with DNS settings of its own");
            return ProfilesStore.select(uid);
        }).then(function () {
            return runner._editorWait();
        }).then(function () {
            // Asked, and answered "keep disabled": the file is saved, the overwrite stays off.
            editor.smokeOpenDnsWith(typed, true);
            saving = editor.smokeSave();
            return runner._editorWait();
        }).then(function () {
            const asked = editor.smokeProtectionState();
            // A question is a dialog of its own size over the editor, not a band across the window.
            const sized = asked.inside && asked.width <= mainWindow.width * 0.6;
            runner.record("dnsProtectionAsks",
                asked.open && asked.overEditor && sized && asked.title === I18n.t("kde.settings.dnsProtectionTitle")
                && asked.ok === I18n.t("kde.settings.dnsProtectionEnable") && asked.cancel === I18n.t("kde.settings.dnsProtectionKeep"),
                Math.round(asked.width) + "x" + Math.round(asked.height) + " over the editor" + (asked.inside ? ", inside the window" : ", outside the window")
                + "; " + [asked.title, asked.ok, asked.cancel].join(" / "));
            runner.record("dialog:dns-protection",
                asked.open && Backend.captureWindow(Backend.smokeDir + "/dialog-dns-protection.png"),
                Backend.smokeDir + "/dialog-dns-protection.png");
            editor.smokeAnswerProtection(false);
            return saving;
        }).then(function (result) {
            return runner._editorWait().then(function () {
                return String(result);
            });
        }).then(function (result) {
            const off = !editor.overwriteEnabled();
            runner.record("dnsProtectionKeepsOff", result === "saved" && off,
                result + ", the overwrite " + (off ? "off" : "on"));
            // Asked again, and answered "enable anyway": the file's settings are in
            // force, where the subscription has its own of the same name.
            editor.smokeOpenDnsWith(typed, true);
            saving = editor.smokeSave();
            return runner._editorWait();
        }).then(function () {
            if (!editor.smokeProtectionState().open)
                runner.record("dnsProtectionEnables", false, "the question did not open again");
            editor.smokeAnswerProtection(true);
            return saving;
        }).then(function (result) {
            how = String(result);
            return runner._editorWait();
        }).then(function () {
            return Api.getRuntimeYaml();
        }).then(function (yaml) {
            const text = typeof yaml === "string" ? yaml : "";
            const on = editor.overwriteEnabled();
            const line = text.indexOf("prefer-h3: true") >= 0;
            runner.record("dnsProtectionEnables", how === "saved" && on && line,
                how + ", the overwrite " + (on ? "on" : "off") + " for the profile, the file's line in the running configuration: " + line);
            // Back as it was: the overwrite off for this profile, the first profile in use again.
            editor.smokeOpenDnsWith(before, false);
            return editor.smokeSave();
        }).then(function () {
            return runner._editorWait();
        }).then(function () {
            const off = !editor.overwriteEnabled();
            runner.record("dnsProtectionRestores", off, off ? "the overwrite off" : "the overwrite still on");
            return ProfilesStore.select(runner._smokeProfileUid);
        }).catch(function (err) {
            runner.record("dnsEditorSaves", false, "the check stopped: "
                + (err && err.message ? String(err.message) : JSON.stringify(err)).slice(0, 300));
        });
    }

    /** What is wrong with where a dialog lies, as `shown` describes it; nothing when it lies inside the window. */
    function _dialogInsideProblems(shown) {
        const problems = [];
        if (!shown || !shown.open)
            return ["closed"];
        if (shown.left < -0.5 || shown.top < -0.5 || shown.left + shown.width > mainWindow.width + 0.5
            || shown.top + shown.height > mainWindow.height + 0.5)
            problems.push("lies outside the " + Math.round(mainWindow.width) + "x" + Math.round(mainWindow.height) + " window: "
                + Math.round(shown.width) + "x" + Math.round(shown.height) + " at " + Math.round(shown.left) + "," + Math.round(shown.top));
        return problems;
    }

    /**
     * The TUN settings, as Clash Verge Rev's dialog has them. The core knows
     * four stacks, and the dialog offers all four and shows the one the core
     * runs with (mips, mihomo's own, where the configuration names none); it
     * saves every setting it offers, and what it saves is what the core runs
     * with until something is changed. Addresses to leave out of the routes
     * are refused, with OK off, until they are CIDR blocks. Choosing Hijack
     * turns Auto Route and Auto Redirect on, and without them it is Native.
     * Each DNS mode has a line of its own under the list, naming no other
     * system, and the dialog shows its last row in a window of the usual size,
     * where the rows lie in two columns; in the smallest window they come one
     * under the other.
     */
    function _checkTunDialog(page) {
        const running = (ClashStore.baseConfig && ClashStore.baseConfig.tun) ? ClashStore.baseConfig.tun : {};
        const on = function (key) { return running[key] !== undefined ? Boolean(running[key]) : undefined; };
        const coreStack = String(running.stack ? running.stack : "mips").toLowerCase();
        runner._tunBefore = runner._tunOfCore();
        let shown = page.smokeTunDialogState();

        // 1. What is offered, and what is on show.
        const problems = [];
        if (shown.stacks !== "system,gvisor,mixed,mips")
            problems.push("offers the stacks " + shown.stacks);
        if (shown.stackNames !== "System,gVisor,Mixed,Mips")
            problems.push("names them " + shown.stackNames);
        if (shown.dnsModes !== ",disabled,native,hijack")
            problems.push("offers the DNS modes " + shown.dnsModes);
        if (shown.stack !== coreStack)
            problems.push("shows " + shown.stack + " where the core runs with " + coreStack);
        if (shown.okEnabled !== true)
            problems.push("OK is not on offer");
        if (!shown.resetOnShow)
            problems.push("has no reset button on show");
        for (let i = 0; i < shown.hints.length; i += 2) {
            if (!(shown.hints[i] > 0 && shown.hints[i + 1] > 0))
                problems.push("a hint is not on show");
        }
        // In a window of the usual size the rows lie in two columns: the
        // routing after the device, at its right or at its left where the
        // application reads from there, both starting at the same line and
        // inside what the dialog shows.
        const columns = shown.columnGeometry;
        const sideBySide = shown.columns === 2 && Math.abs(columns[1][1] - columns[0][1]) <= 1
            && (runner.fromTheRight
                ? columns[1][0] + columns[1][2] <= columns[0][0] + 1 && columns[1][0] >= 0
                    && columns[0][0] + columns[0][2] <= shown.contentWidth + 1
                : columns[1][0] >= columns[0][0] + columns[0][2] - 1 && columns[0][0] >= 0
                    && columns[1][0] + columns[1][2] <= shown.contentWidth + 1);
        if (!sideBySide)
            problems.push("the rows do not lie in two columns: " + JSON.stringify(columns) + " in " + Math.round(shown.contentWidth));
        const outside = runner._dialogInsideProblems(shown);
        const centred = Math.abs(shown.left + shown.width / 2 - mainWindow.width / 2) <= 1
            && Math.abs(shown.top + shown.height / 2 - mainWindow.height / 2) <= 1;
        record("tunDialogOffers", problems.length === 0 && outside.length === 0 && centred,
            (problems.length === 0 ? "four stacks, " + coreStack + " on show" : problems.join("; "))
            + (outside.length === 0 ? "" : "; " + outside.join("; "))
            + (centred ? "" : "; off centre")
            + "; " + Math.round(shown.width) + "x" + Math.round(shown.height) + " at " + Math.round(shown.left) + "," + Math.round(shown.top));

        // 2. The section as it stands for saving, against what the core runs with.
        const tun = shown.section;
        const saved = [];
        const keys = Object.keys(tun).sort();
        const wanted = ["auto-detect-interface", "auto-redirect", "auto-route", "device", "dns-hijack", "dns-mode", "mtu",
            "route-exclude-address", "stack", "strict-route"];
        if (keys.join(",") !== wanted.join(","))
            saved.push("saves " + keys.join(","));
        if (tun.stack !== coreStack)
            saved.push("would save the stack " + tun.stack);
        if (tun.device !== String(running.device ? running.device : "Mihomo"))
            saved.push("device " + tun.device);
        const autoRoute = on("autoRoute") === undefined ? true : on("autoRoute");
        if (tun["auto-route"] !== autoRoute)
            saved.push("auto-route " + tun["auto-route"]);
        if (tun["auto-redirect"] !== (autoRoute && Boolean(on("autoRedirect"))))
            saved.push("auto-redirect " + tun["auto-redirect"]);
        const autoDetect = on("autoDetectInterface") === undefined ? true : on("autoDetectInterface");
        if (tun["auto-detect-interface"] !== autoDetect)
            saved.push("auto-detect-interface " + tun["auto-detect-interface"]);
        if (tun["strict-route"] !== Boolean(on("strictRoute")))
            saved.push("strict-route " + tun["strict-route"]);
        const hijack = (running.dnsHijack && typeof running.dnsHijack.length === "number" && running.dnsHijack.length > 0)
            ? running.dnsHijack.join(",") : "any:53";
        if (tun["dns-hijack"].join(",") !== hijack)
            saved.push("dns-hijack " + tun["dns-hijack"].join(","));
        if (tun["dns-mode"] !== (running.dnsMode ? String(running.dnsMode) : ""))
            saved.push("dns-mode " + tun["dns-mode"]);
        if (tun.mtu !== Number(running.mtu ? running.mtu : 1500))
            saved.push("mtu " + tun.mtu);
        const excluded = (running.routeExcludeAddress && typeof running.routeExcludeAddress.length === "number")
            ? running.routeExcludeAddress.join(",") : "";
        if (tun["route-exclude-address"].join(",") !== excluded)
            saved.push("route-exclude-address " + tun["route-exclude-address"].join(","));
        record("tunDialogSavesWhatRuns", saved.length === 0, saved.length === 0 ? "every setting, as the core has it" : saved.join("; "));

        // 3. Addresses to leave out of the routes.
        page.smokeTunDialogFill({ "autoRoute": true, "routeExcludeAddress": ["192.168.0.0/16, fd00::/8"] });
        shown = page.smokeTunDialogState();
        const taken = shown.okEnabled === true && shown.section["route-exclude-address"].join(",") === "192.168.0.0/16,fd00::/8";
        page.smokeTunDialogFill({ "autoRoute": true, "routeExcludeAddress": ["192.168.0.0/16, 10.0.0.0/33"] });
        shown = page.smokeTunDialogState();
        const refused = shown.valid === false && shown.okEnabled === false && shown.invalid === "10.0.0.0/33"
            && shown.section["route-exclude-address"].join(",") === "192.168.0.0/16";
        // They only tell with Auto Route, on.
        page.smokeTunDialogFill({ "autoRoute": false, "routeExcludeAddress": ["10.0.0.0/33"] });
        shown = page.smokeTunDialogState();
        const unchecked = shown.okEnabled === true && shown.section["auto-route"] === false && shown.section["auto-redirect"] === false;
        const after = page.smokeTunDialogState();
        record("tunDialogAddresses", taken && refused && unchecked,
            "CIDR blocks " + (taken ? "taken" : "not taken") + "; 10.0.0.0/33 " + (refused ? "refused with OK off" : "not refused")
            + (refused ? "" : " (valid " + after.valid + ", OK " + after.okEnabled + ", invalid " + after.invalid
                + "; typed " + JSON.stringify(after.excludeText) + "; parsed " + after.excludeJson
                + "; saved " + after.section["route-exclude-address"].join(",") + ")")
            + "; unchecked " + (unchecked ? "without" : "with") + " Auto Route");

        // 4. Hijack forces every DNS query to mihomo with rules that are part of Auto Redirect,
        //    which needs Auto Route: choosing it turns both on, and without either it is Native.
        page.smokeTunDialogFill({ "autoRoute": false, "dnsMode": "disabled" });
        page.smokeTunDialogChooseDnsMode("hijack");
        shown = page.smokeTunDialogState();
        const chosen = shown.dnsMode === "hijack" && shown.section["auto-route"] === true && shown.section["auto-redirect"] === true;
        page.smokeTunDialogSwitchAutoRedirect(false);
        shown = page.smokeTunDialogState();
        const withoutRedirect = shown.dnsMode === "native" && shown.section["auto-route"] === true && shown.section["auto-redirect"] === false;
        page.smokeTunDialogChooseDnsMode("hijack");
        page.smokeTunDialogSwitchAutoRoute(false);
        shown = page.smokeTunDialogState();
        const withoutRoute = shown.dnsMode === "native" && shown.section["auto-route"] === false && shown.section["auto-redirect"] === false;
        // Other modes leave the switches alone, and a switch leaves them alone.
        page.smokeTunDialogFill({ "autoRoute": true, "autoRedirect": true, "dnsMode": "native" });
        page.smokeTunDialogSwitchAutoRedirect(false);
        shown = page.smokeTunDialogState();
        const nativeStays = shown.dnsMode === "native" && shown.section["auto-redirect"] === false;
        // A configuration that says Hijack without Auto Redirect does what Native does, and is shown as it.
        page.smokeTunDialogFill({ "autoRoute": true, "autoRedirect": false, "dnsMode": "hijack" });
        shown = page.smokeTunDialogState();
        const asNative = shown.dnsMode === "native" && shown.section["dns-mode"] === "native" && shown.section["auto-redirect"] === false;
        page.smokeTunDialogFill({ "autoRoute": true, "autoRedirect": true, "dnsMode": "hijack" });
        shown = page.smokeTunDialogState();
        const kept = shown.dnsMode === "hijack" && shown.section["auto-redirect"] === true;
        record("tunDialogHijack", chosen && withoutRedirect && withoutRoute && nativeStays && asNative && kept,
            "Hijack " + (chosen ? "turns both on" : "does not turn both on: " + JSON.stringify(shown.section))
            + "; without Auto Redirect " + (withoutRedirect ? "Native" : shown.dnsMode)
            + "; without Auto Route " + (withoutRoute ? "Native" : shown.dnsMode)
            + "; Native " + (nativeStays ? "stays" : "does not stay")
            + "; saved without Auto Redirect " + (asNative ? "shows as Native" : "shows as " + shown.dnsMode)
            + "; saved with it " + (kept ? "stays Hijack" : "is " + shown.dnsMode));

        // 5. Each mode has a line of its own under the list, as each stack has:
        //    another one than the rest, with room for its text, naming no other
        //    system. And with the longest of them chosen, in a window of the
        //    usual size, the dialog shows its last row without being scrolled:
        //    one line for the four modes made it taller than that window.
        const modes = ["", "disabled", "native", "hijack"];
        const lines = [];
        const lineProblems = [];
        // The lines the mode's hint takes in each of the four modes.
        const modeLines = [];
        let toSpare = Infinity;
        for (let i = 0; i < modes.length; i++) {
            page.smokeTunDialogChooseDnsMode(modes[i]);
            shown = page.smokeTunDialogState();
            const name = modes[i] ? modes[i] : "auto";
            if (typeof shown.modeHint !== "string" || shown.modeHint.length === 0)
                lineProblems.push(name + " has no line");
            else if (lines.indexOf(shown.modeHint) >= 0)
                lineProblems.push(name + " has the line of another mode");
            else if (/windows|macos|mac os|darwin/i.test(shown.modeHint))
                lineProblems.push(name + " names another system");
            if (!(shown.modeHintRoom[0] > 0 && shown.modeHintRoom[1] >= shown.modeHintRoom[2] - 1))
                lineProblems.push(name + " has its line cut: " + shown.modeHintRoom.join("x"));
            lines.push(shown.modeHint);
            modeLines.push(shown.hintLines[1]);
            toSpare = Math.min(toSpare, shown.contentHeight - shown.lastRowBottom);
            const outside = runner._dialogInsideProblems(shown);
            for (let j = 0; j < outside.length; j++)
                lineProblems.push(name + ": " + outside[j]);
        }
        if (toSpare < -1)
            lineProblems.push("the last row is out of sight without scrolling, by " + Math.round(-toSpare) + " px");
        // For whoever tunes the texts: the lines each of the nine lines under
        // the controls takes (stack, DNS mode, device, DNS hijack, Auto route,
        // Auto redirect, Strict route, Auto-detect interface, addresses left
        // out), then those of the DNS mode's in each of its modes.
        // The lines are set in the usual size, as a field's text is: the user
        // found the small size too small to read.
        if (Math.abs(shown.fontSizes[0] - shown.fontSizes[1]) > 0.5)
            lineProblems.push("the lines are " + shown.fontSizes[0] + " px where a field's text is " + shown.fontSizes[1] + " px");
        record("tunDialogModeHints", lineProblems.length === 0,
            (lineProblems.length === 0 ? "a line of its own for each of the four, the last row shown with "
                + Math.round(toSpare) + " px to spare" : lineProblems.join("; "))
            + "; lines " + shown.hintLines.join("/") + ", the modes " + modeLines.join("/")
            + "; font " + shown.fontSizes.join("/") + " px (line, field, small)");

        // 6. Back to the defaults.
        page.smokeTunDialogFill({ "stack": "gVisor", "device": "tun9", "autoRoute": false, "autoRedirect": true,
            "dnsMode": "native", "mtu": 9000, "strictRoute": true, "routeExcludeAddress": ["10.0.0.0/8"] });
        page.smokeTunDialogReset();
        shown = page.smokeTunDialogState();
        const tun2 = shown.section;
        const reset = shown.stack === "mips" && shown.dnsMode === "" && tun2.stack === "mips" && tun2.device === "Mihomo"
            && tun2["auto-route"] === true && tun2["auto-redirect"] === false && tun2["strict-route"] === false
            && tun2["auto-detect-interface"] === true && tun2["dns-hijack"].join(",") === "any:53" && tun2["dns-mode"] === ""
            && tun2.mtu === 1500 && tun2["route-exclude-address"].join(",") === "";
        record("tunDialogReset", reset, reset ? "the defaults" : JSON.stringify(tun2));
    }

    // ---- The import from Clash Verge Rev ----

    /** A stand-in for an installation of Clash Verge Rev, a copy of the run's own files, and what was on show before the check. */
    readonly property string _cvrSource: Backend.smokeDir + "/cvr-import/source"
    readonly property string _cvrBefore: Backend.smokeDir + "/cvr-import/before"
    readonly property string _cvrUid: "RImport0001"
    readonly property string _cvrName: "Imported from Clash Verge Rev"
    property string _cvrDataDir: ""
    property string _cvrProfileBefore: ""
    property string _cvrLogLevelBefore: ""
    /** The files the stand-in holds: what the import is to copy, with the three of its own folder. */
    property int _cvrProfileFiles: 0

    /** Writes a file of the stand-in; counts the profile files among them. */
    function _cvrWrite(path: string, text: string) {
        if (!Backend.smokeWriteFile(path, text))
            runner.record("cvrImportDialog", false, "could not write " + path);
        else if (path.indexOf(runner._cvrSource + "/profiles/") === 0)
            runner._cvrProfileFiles++;
    }

    /**
     * The import from Clash Verge Rev, as its dialog does it. A run keeps to
     * its own folders, where there is no such installation: the dialog says so
     * and offers nothing. Pointed at a stand-in for one, it imports: the files
     * are copied, and from then on what the application shows is what was
     * imported — and what it keeps, since it holds its configuration in memory
     * and writes that back to the files when it ends. After an import the
     * application is to start again, which sets up all else the files decide;
     * the run goes on instead, and brings its own files back the same way.
     */
    function _startCvrImportCheck() {
        runner._cvrProfileBefore = ProfilesStore.current;
        runner._cvrLogLevelBefore = String((VergeStore.config && VergeStore.config.app_log_level) || "");
        runner._cvrProfileFiles = 0;
        Api.getAppDir().then(function (dir) {
            const data = String(dir);
            runner._cvrDataDir = data;
            // The run's own files, each as it is on disk, to be brought back after the check.
            const own = ["profiles.yaml", "config.yaml", "verge.yaml"];
            for (let i = 0; i < ProfilesStore.items.length; ++i) {
                const item = ProfilesStore.items[i];
                if (item && item.file && own.indexOf("profiles/" + item.file) < 0)
                    own.push("profiles/" + item.file);
            }
            for (let i = 0; i < own.length; ++i) {
                const text = Backend.smokeReadFile(data + "/" + own[i]);
                if (text.length > 0)
                    Backend.smokeWriteFile(runner._cvrBefore + "/" + own[i], text);
            }
            // The stand-in: the two global extensions and a local profile of its own, in use.
            const source = runner._cvrSource;
            let merge = Backend.smokeReadFile(data + "/profiles/Merge.yaml");
            if (merge.length === 0)
                merge = "# The stand-in's merge\n";
            let script = Backend.smokeReadFile(data + "/profiles/Script.js");
            if (script.length === 0)
                script = "function main(config) {\n    return config;\n}\n";
            runner._cvrWrite(source + "/profiles/Merge.yaml", merge);
            runner._cvrWrite(source + "/profiles/Script.js", script);
            runner._cvrWrite(source + "/profiles/" + runner._cvrUid + ".yaml",
                "mixed-port: 7897\nmode: rule\nlog-level: info\nproxies: []\nproxy-groups: []\nrules:\n  - MATCH,DIRECT\n");
            runner._cvrWrite(source + "/profiles.yaml",
                "current: " + runner._cvrUid + "\nitems:\n"
                + "  - uid: Merge\n    type: merge\n    name: Merge\n    file: Merge.yaml\n"
                + "  - uid: Script\n    type: script\n    name: Script\n    file: Script.js\n"
                + "  - uid: " + runner._cvrUid + "\n    type: local\n    name: " + runner._cvrName + "\n    file: " + runner._cvrUid + ".yaml\n"
                + "    updated: 1769000000000\n");
            runner._cvrWrite(source + "/config.yaml", "mixed-port: 7897\nmode: rule\nlog-level: info\n");
            // The settings as the run has them on disk, but for the level of the application's own log:
            // that one shows whether the settings on show are the imported ones.
            let settings = Backend.smokeReadFile(data + "/verge.yaml");
            if (/^app_log_level:/m.test(settings))
                settings = settings.replace(/^app_log_level:.*$/m, "app_log_level: warn");
            else
                settings += (settings.length > 0 && settings.charAt(settings.length - 1) !== "\n" ? "\n" : "") + "app_log_level: warn\n";
            runner._cvrWrite(source + "/verge.yaml", settings);
            mainWindow.switchPage("settings");
            cvrImportOpenTimer.start();
        }, function (err) {
            runner.record("cvrImportDialog", false, "the data folder is unknown: " + JSON.stringify(err));
            runner._verifyCloseHides();
        });
    }

    readonly property Timer cvrImportOpenTimer: Timer {
        interval: 400
        repeat: false
        onTriggered: {
            const page = runner.mainWindow.pageStack.currentItem;
            const dialog = page.smokeCvrImportDialog();
            // The application must not start again in the middle of the run.
            dialog.restarts = false;
            const opening = dialog.loadAndOpen();
            cvrImportFoundTimer.start();
        }
    }

    property var _resumeCvr: null

    /** A moment, for the dialog to close after an import. */
    readonly property Timer cvrImportClosedTimer: Timer {
        interval: 400
        onTriggered: {
            const resume = _resumeCvr;
            _resumeCvr = null;
            if (resume)
                resume();
        }
    }

    function _cvrWait(): var {
        return new Promise(function (resolve) {
            _resumeCvr = resolve;
            cvrImportClosedTimer.start();
        });
    }

    readonly property Timer cvrImportFoundTimer: Timer {
        interval: 400
        repeat: false
        onTriggered: {
            const page = runner.mainWindow.pageStack.currentItem;
            const dialog = page.smokeCvrImportDialog();
            const without = dialog.summary;
            const path = Backend.smokeDir + "/dialog-cvr-import.png";
            dialog.smokePointAt(runner._cvrSource).then(function (found) {
                const captured = Backend.captureWindow(path);
                const offers = Boolean(found && found.found === true && dialog.canImport);
                runner.record("cvrImportDialog", dialog.visible && Boolean(without && without.found === false) && offers
                    && found.profileCount === runner._cvrProfileFiles && captured,
                    (without ? (without.found ? "finds an installation where there is none" : "no installation in the run's folders") : "nothing looked for yet")
                    + "; pointed at the stand-in: " + (offers ? "found" : "not found") + ", " + (found ? found.profileCount : 0) + " of "
                    + runner._cvrProfileFiles + " profile files" + (dialog.canImport ? ", Import Data on offer" : ", nothing on offer")
                    + (captured ? "" : ", not captured"));
                if (!offers)
                    return null;
                return dialog.runImport().then(function (report) {
                    // The dialog takes a moment to close.
                    return runner._cvrWait().then(function () {
                        return report;
                    });
                });
            }).then(function (report) {
                if (!report) {
                    runner.record("cvrImportTakesEffect", false, "nothing was imported");
                    return false;
                }
                const data = runner._cvrDataDir;
                let shown = null;
                for (let i = 0; i < ProfilesStore.items.length; ++i) {
                    if (ProfilesStore.items[i] && ProfilesStore.items[i].uid === runner._cvrUid)
                        shown = ProfilesStore.items[i];
                }
                const level = String((VergeStore.config && VergeStore.config.app_log_level) || "");
                const inTheFolder = Backend.smokeReadFile(data + "/profiles.yaml").indexOf(runner._cvrName) >= 0
                    && Backend.smokeReadFile(data + "/profiles/" + runner._cvrUid + ".yaml").length > 0
                    && Backend.smokeReadFile(data + "/verge.yaml").indexOf("app_log_level: warn") >= 0;
                const copied = Number(report.copiedFiles);
                const wanted = runner._cvrProfileFiles + 3;
                runner.record("cvrImportTakesEffect", !dialog.visible && copied === wanted && Boolean(shown && shown.name === runner._cvrName)
                    && ProfilesStore.current === runner._cvrUid && level === "warn" && inTheFolder,
                    (dialog.visible ? "the dialog stays open; " : "") + copied + " files copied of " + wanted
                    + "; the profile " + (shown ? "on show" : "not on show") + (ProfilesStore.current === runner._cvrUid ? ", in use" : ", not in use")
                    + "; the log level " + (level || "unset") + (inTheFolder ? "; the files in the data folder" : "; the files not in the data folder")
                    + (dialog.errorMsg ? "; " + dialog.errorMsg : ""));
                // The run's own files, brought back as an import brings them.
                return Api.importFromClashVergeRev(runner._cvrBefore);
            }).then(function (report) {
                if (report === false)
                    return false;
                return Promise.all([ProfilesStore.refresh(), VergeStore.refresh()]).then(function () {
                    return ProfilesStore.select(runner._cvrProfileBefore);
                }).then(function () {
                    return report;
                });
            }).then(function (report) {
                if (report === false)
                    return;
                let left = false;
                for (let i = 0; i < ProfilesStore.items.length; ++i) {
                    if (ProfilesStore.items[i] && ProfilesStore.items[i].uid === runner._cvrUid)
                        left = true;
                }
                const level = String((VergeStore.config && VergeStore.config.app_log_level) || "");
                runner.record("cvrImportRestores", Boolean(report) && !left && ProfilesStore.current === runner._cvrProfileBefore && level === runner._cvrLogLevelBefore,
                    (report ? "" : "not brought back; ") + (left ? "the stand-in's profile still on show; " : "")
                    + "the profile in use " + (ProfilesStore.current === runner._cvrProfileBefore ? "as before" : ProfilesStore.current + " instead of " + runner._cvrProfileBefore)
                    + ", the log level " + level);
            }).catch(function (err) {
                runner.record("cvrImportTakesEffect", false, "the check stopped: "
                    + (err && err.detail ? String(err.detail) : (err && err.message ? String(err.message) : JSON.stringify(err))).slice(0, 300));
            }).then(function () {
                runner._verifyCloseHides();
            });
        }
    }

    function _verifyCloseHides() {
        mainWindow.switchPage("proxies");
        mainWindow.close();
        const hid = !mainWindow.visible;
        record("closeHidesToTray", hid, "visible after close=" + mainWindow.visible);
        mainWindow.show();
        finishTimer.start();
    }

    property string _rulesFileSaved: ""
    property string _misspeltList: ""

    readonly property Timer finishTimer: Timer {
        interval: 250
        repeat: false
        onTriggered: {
            // The banner of the manual refresh was given no time: the default for a success is
            // 3.5 s, and by now it must have gone instead of staying over the page's toolbar.
            runner.recordIcon("rulesIconBundled", runner.rulesIconProbe);
            runner.recordIcon("scriptLogsIconBundled", runner.scriptLogsIconProbe);
            runner.recordIcon("scriptIconBundled", runner.scriptIconProbe);
            runner.recordIcon("chainIconBundled", runner.chainIconProbe);
            const refreshed = I18n.t("kde.proxies.refreshed");
            runner.record("noticeGoesAway", !Notice.items.some(function (item) { return item.text === refreshed; }),
                Notice.items.map(function (item) { return item.text; }).join(" | ") || "none left");
            let passed = true;
            for (let i = 0; i < runner.checks.length; ++i)
                passed = passed && runner.checks[i].ok;
            Backend.smokeFinish(passed, JSON.stringify(runner.checks));
        }
    }
}
