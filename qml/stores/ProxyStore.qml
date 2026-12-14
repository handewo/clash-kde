// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * Proxy groups, nodes, and providers snapshot from `get_proxy_view`.
 */
QtObject {
    id: store

    property var view: null
    property var groups: []
    property var providers: []
    property var globalGroup: null
    property var records: ({})
    property string directProxy: ""
    property bool loading: false
    property string lastError: ""

    /**
     * Groups to show for the active outbound mode (`global` → GLOBAL group,
     * `direct` → none, `rule` → non-hidden proxy groups).
     */
    function visibleGroups(mode: string): var {
        const m = (mode || "rule").toLowerCase();
        if (m === "direct")
            return [];
        if (m === "global")
            return globalGroup ? [globalGroup] : [];
        if (!Array.isArray(groups))
            return [];
        return groups.filter(function (g) {
            return g && !g.hidden;
        });
    }

    /**
     * Resolves a `ProxyMemberRef` (`group` / `node` / `unresolved`) against
     * `view.records` and `view.groups` into a flat UI-ready object.
     */
    function resolveMember(ref: var): var {
        if (!ref || typeof ref !== "object")
            return null;
        if (ref.kind === "node") {
            const rec = (records && ref.recordId) ? records[ref.recordId] : null;
            if (rec) {
                return {
                    "kind": "node",
                    "name": rec.name,
                    "type": rec.type || "",
                    "history": Array.isArray(rec.history) ? rec.history : [],
                    "udp": Boolean(rec.udp),
                    "tfo": Boolean(rec.tfo),
                    "xudp": Boolean(rec.xudp),
                    "testUrl": rec.testUrl || "",
                    "source": rec.source || null
                };
            }
            return {
                "kind": "node",
                "name": ref.name || "",
                "type": "",
                "history": [],
                "udp": false,
                "tfo": false,
                "xudp": false,
                "testUrl": "",
                "source": null
            };
        }
        if (ref.kind === "group") {
            let found = null;
            if (Array.isArray(groups)) {
                for (let i = 0; i < groups.length; ++i) {
                    if (groups[i] && groups[i].name === ref.name) {
                        found = groups[i];
                        break;
                    }
                }
            }
            return {
                "kind": "group",
                "name": ref.name || "",
                "type": found ? (found.type || "Group") : "Group",
                "now": found ? (found.now || "") : "",
                "history": found && Array.isArray(found.history) ? found.history : [],
                "udp": found ? Boolean(found.udp) : false,
                "tfo": false,
                "xudp": false,
                "testUrl": found ? (found.testUrl || "") : "",
                "source": null
            };
        }
        return {
            "kind": "unresolved",
            "name": ref.name || "",
            "type": ref.reason || "unresolved",
            "history": [],
            "udp": false,
            "tfo": false,
            "xudp": false,
            "testUrl": "",
            "source": null
        };
    }

    /**
     * Reloads the proxy groups and their nodes from the running core.
     *
     * `manual` is set by the Refresh button: reloading usually changes
     * nothing visible, so the outcome is reported. The automatic
     * refreshes (every 15 s, after each change) stay silent.
     */
    function refresh(manual: bool): var {
        loading = true;
        return Api.getProxyView().then(function (data) {
            view = data;
            groups = (data && Array.isArray(data.groups)) ? data.groups : [];
            providers = (data && Array.isArray(data.providers)) ? data.providers : [];
            globalGroup = (data && data.global) ? data.global : null;
            records = (data && data.records && typeof data.records === "object") ? data.records : {};
            directProxy = (data && data.direct) ? String(data.direct) : "";
            lastError = "";
            loading = false;
            if (manual)
                Notice.success(I18n.t("kde.proxies.refreshed"), I18n.t("kde.proxies.groupCount", { "count": groups.length }));
        }, function (err) {
            lastError = (err && err.detail) ? String(err.detail) : "";
            loading = false;
            if (manual)
                Notice.error(I18n.t("kde.proxies.refreshFailed"), lastError);
        });
    }

    function switchNode(groupName: string, nodeName: string): var {
        return Api.switchProxyNode(groupName, nodeName, false).then(function () {
            return Api.recordSelectedNode(groupName, nodeName).catch(function () {});
        }).then(function () {
            return refresh();
        }, function (err) {
            Notice.error(I18n.t("kde.proxies.switchFailed"), (err && err.detail) ? String(err.detail) : "");
        });
    }
}
