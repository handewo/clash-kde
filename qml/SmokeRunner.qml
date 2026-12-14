// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick

import io.github.handewo.clash_kde

/**
 * Headless M3 end-to-end self-test suite for `--smoke` (running against the
 * real `clash-core` backend + in-process `--mock-mihomo`).
 */
QtObject {
    id: runner

    required property var mainWindow

    readonly property var pages: ["proxies", "profiles", "connections", "rules", "logs", "unlock", "settings"]
    property var checks: []
    property int _pageIndex: 0
    property bool _started: false

    function record(name: string, ok: bool, detail: string) {
        checks.push({
            "name": name,
            "ok": ok,
            "detail": detail || ""
        });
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

        // 1. i18n en <-> zh live check. Both sides are set explicitly: a fresh
        //    configuration takes the session's language, whatever it is.
        I18n.setLanguage("en");
        const enTitle = I18n.t("kde.nav.proxies");
        I18n.setLanguage("zh");
        const zhTitle = I18n.t("kde.nav.proxies");
        const zhHelper = I18n.t("kde.settings.systemProxy") + I18n.runMode("NotRunning") + I18n.serviceState("notInstalled")
            + I18n.unlockStatus("No (IP Banned)") + I18n.colon + I18n.t("kde.profiles.usage", { "used": "1", "total": "2" });
        // Leave the UI in the language the run was asked to screenshot.
        I18n.setLanguage(Backend.smokeLanguage.length > 0 ? Backend.smokeLanguage : "en");
        record("i18nSwitch", enTitle === "Proxies" && zhTitle === "代理", enTitle + " / " + zhTitle);
        record("i18nHelpers", zhHelper === "系统代理未运行未安装不可用：1 / 2", zhHelper);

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
                    const mergeBefore = created.option ? created.option.merge : null;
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
                    });
                }
                return Promise.resolve();
            }, function (err) {
                record("profileCreated", false, JSON.stringify(err));
            });
        }).then(function () {
            // 4. Refresh proxies, switch Proxy -> Singapore 01, verify `now` updates
            // A manual reload reports its outcome: reloading alone changes nothing visible.
            return ProxyStore.refresh(true).then(function () {
                runner.record("manualRefreshReports", Notice.items.some(function (item) {
                    return item.text === I18n.t("kde.proxies.refreshed");
                }), JSON.stringify(Notice.items));
                const hasGroups = ProxyStore.groups.length >= 3;
                record("proxyGroupsLoaded", hasGroups, "groups=" + ProxyStore.groups.length);
                return ProxyStore.switchNode("Proxy", "Singapore 01");
            }).then(function () {
                const grp = _findGroup("Proxy");
                const now = grp ? String(grp.now || "") : "";
                const memberCount = (grp && grp.members && typeof grp.members.length === "number") ? grp.members.length : 0;
                record("proxyNodesRendered", memberCount >= 5, "Proxy.members=" + memberCount);
                record("switchProxyNode", now === "Singapore 01", "Proxy.now=" + now);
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
            // 7. M4 parity checks: unlock items, QR SVG, share links, proxy providers, CVR detect, color scheme
            Backend.setColorScheme("dark");
            Backend.setColorScheme("system");
            record("proxyProvidersLoaded", ProxyStore.providers.length >= 1, "providers=" + ProxyStore.providers.length);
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
            runner._pageIndex = 0;
            runner._captureNextPage();
        }
    }

    function _captureNextPage() {
        if (_pageIndex >= pages.length) {
            _dialogIndex = 0;
            _captureNextDialog();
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
            runner._pageIndex++;
            runner._captureNextPage();
        }
    }

    /** The pages whose second-level dialog is captured as well. */
    readonly property var dialogs: ["profiles", "settings"]
    property int _dialogIndex: 0

    function _captureNextDialog() {
        if (_dialogIndex >= dialogs.length) {
            _verifyCloseHides();
            return;
        }
        mainWindow.switchPage(dialogs[_dialogIndex]);
        dialogOpenTimer.start();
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
            if (page && page.smokeCloseDialog)
                page.smokeCloseDialog();
            runner._dialogIndex++;
            runner._captureNextDialog();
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

    readonly property Timer finishTimer: Timer {
        interval: 250
        repeat: false
        onTriggered: {
            let passed = true;
            for (let i = 0; i < runner.checks.length; ++i)
                passed = passed && runner.checks[i].ok;
            Backend.smokeFinish(passed, JSON.stringify(runner.checks));
        }
    }
}
