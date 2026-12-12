// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * Proxy latency measurement & cache (port of Clash Verge Rev's
 * `src/services/delay.ts`).
 *
 * Delay sentinel values:
 * - `-2`: measurement currently in flight
 * - `-1`: never measured
 * - `0`: timed out / unreachable
 * - `> 0`: latency in milliseconds
 */
QtObject {
    id: delay

    readonly property string defaultTestUrl: "https://www.gstatic.com/generate_204"
    readonly property int defaultTimeoutMs: 5000
    readonly property int cacheTtlMs: 30 * 60 * 1000
    readonly property int maxConcurrency: 6

    /** Incremented whenever cached delays change so QML bindings refresh. */
    property int version: 0
    property bool testingAny: false
    property int _activeCount: 0
    property var _cache: null

    Component.onCompleted: _cache = new Map()

    function _ensureCache() {
        if (!_cache)
            _cache = new Map();
    }

    function _key(groupName: string, nodeName: string): string {
        return (groupName || "") + "::" + (nodeName || "");
    }

    function _effectiveUrl(groupUrl: string, memberUrl: string): string {
        if (memberUrl && memberUrl.length > 0)
            return memberUrl;
        if (groupUrl && groupUrl.length > 0)
            return groupUrl;
        const cfg = VergeStore.config;
        if (cfg && cfg.default_latency_test && String(cfg.default_latency_test).length > 0)
            return String(cfg.default_latency_test);
        return defaultTestUrl;
    }

    function _effectiveTimeout(): int {
        const cfg = VergeStore.config;
        if (cfg && cfg.default_latency_timeout && Number(cfg.default_latency_timeout) > 0)
            return Number(cfg.default_latency_timeout);
        return defaultTimeoutMs;
    }

    function _set(groupName: string, nodeName: string, value: int) {
        _ensureCache();
        _cache.set(_key(groupName, nodeName), {
            "delay": value,
            "updatedAt": Date.now()
        });
        version++;
    }

    /**
     * Current delay for `member` inside `groupName`. Reads `version` so QML
     * bindings automatically re-evaluate when measurements settle.
     */
    function delayOf(groupName: string, member: var): int {
        const _v = version;
        void _v;
        if (!member || !member.name)
            return -1;
        _ensureCache();
        const hit = _cache.get(_key(groupName, member.name));
        if (hit && (Date.now() - hit.updatedAt) < cacheTtlMs)
            return hit.delay;
        if (member.history && typeof member.history.length === "number" && member.history.length > 0) {
            const last = member.history[member.history.length - 1];
            if (last && last.delay !== undefined)
                return Number(last.delay);
        }
        return -1;
    }

    /**
     * Measures latency for one member node. Returns a Promise resolving to the
     * delay in ms (`0` on timeout/failure).
     */
    function testNode(groupName: string, member: var, groupTestUrl: string): var {
        if (!member || !member.name)
            return Promise.resolve(-1);
        const url = _effectiveUrl(groupTestUrl || "", member.testUrl || "");
        const timeout = _effectiveTimeout();
        _set(groupName, member.name, -2);
        _activeCount++;
        testingAny = true;

        let req;
        if (member.source && member.source.kind === "provider" && member.source.providerName) {
            req = Api.invoke("mihomo_healthcheck_node_in_provider", {
                "provider_name": String(member.source.providerName),
                "proxy_name": String(member.source.proxyName || member.name),
                "test_url": url,
                "timeout": timeout
            });
        } else {
            const targetName = (member.source && member.source.proxyName)
                ? String(member.source.proxyName)
                : String(member.name);
            req = Api.mihomoDelayProxyByName(targetName, url, timeout);
        }

        return req.then(function (res) {
            const ms = (res && res.delay !== undefined) ? Number(res.delay) : 0;
            _set(groupName, member.name, ms);
            _activeCount = Math.max(0, _activeCount - 1);
            testingAny = _activeCount > 0;
            return ms;
        }, function () {
            _set(groupName, member.name, 0);
            _activeCount = Math.max(0, _activeCount - 1);
            testingAny = _activeCount > 0;
            return 0;
        });
    }

    /**
     * Measures latency for all node members of `group` with bounded concurrency.
     */
    function testGroup(group: var): var {
        if (!group || !group.members || typeof group.members.length !== "number")
            return Promise.resolve();
        const tasks = [];
        for (let i = 0; i < group.members.length; ++i) {
            const resolved = ProxyStore.resolveMember(group.members[i]);
            if (!resolved || resolved.kind === "unresolved")
                continue;
            if (resolved.name === "DIRECT" || resolved.name === "REJECT")
                continue;
            tasks.push(resolved);
        }
        if (tasks.length === 0)
            return Promise.resolve();

        let cursor = 0;
        const groupName = String(group.name || "");
        const groupUrl = String(group.testUrl || "");
        const workers = [];
        const poolSize = Math.min(maxConcurrency, tasks.length);

        function runWorker(): var {
            if (cursor >= tasks.length)
                return Promise.resolve();
            const member = tasks[cursor++];
            return testNode(groupName, member, groupUrl).then(runWorker, runWorker);
        }

        for (let w = 0; w < poolSize; ++w)
            workers.push(runWorker());
        return Promise.all(workers);
    }

    function testAll(groupsList: var): var {
        if (!Array.isArray(groupsList) || groupsList.length === 0)
            return Promise.resolve();
        let chain = Promise.resolve();
        for (let i = 0; i < groupsList.length; ++i) {
            const group = groupsList[i];
            chain = chain.then(function () {
                return testGroup(group);
            });
        }
        return chain;
    }

    function formatDelay(ms: int): string {
        if (ms === -2)
            return I18n.t("kde.proxies.testing");
        if (ms === -1)
            return "—";
        if (ms === 0)
            return I18n.t("kde.proxies.timeout");
        return ms + " ms";
    }
}
