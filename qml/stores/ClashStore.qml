// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * Mihomo / Clash configuration, outbound mode, version, and rules state.
 */
QtObject {
    id: store

    property var info: ({})
    property string mode: "rule"
    property string version: ""
    property var baseConfig: ({})
    property var runtimeConfig: null
    property var rules: []
    property var ruleProviders: ({})
    property bool busy: false

    readonly property int mixedPort: (info && info.mixed_port) ? Number(info.mixed_port) : 0
    readonly property string server: (info && info.server) ? String(info.server) : ""
    readonly property int ruleCount: Array.isArray(rules) ? rules.length : 0
    readonly property bool allowLan: Boolean(baseConfig && baseConfig.allowLan)
    readonly property bool ipv6: Boolean(baseConfig && baseConfig.ipv6)
    readonly property bool unifiedDelay: Boolean(baseConfig && baseConfig.unifiedDelay)
    /**
     * How the core looks up the program behind a connection: "always", "strict"
     * (only where a rule needs it) or "off"; "" while unknown. The core reports
     * it capitalised ("Always"), and takes it in lower case.
     */
    readonly property string findProcessMode: (baseConfig && baseConfig.findProcessMode) ? String(baseConfig.findProcessMode).toLowerCase() : ""
    readonly property string logLevel: (baseConfig && baseConfig.logLevel) ? String(baseConfig.logLevel).toLowerCase() : "info"

    /**
     * Reloads the core's configuration, mode, version, rules and providers.
     * With `manual` (the Rules page's Refresh button) the outcome is reported.
     */
    function refresh(manual: bool): var {
        return Promise.all([
            Api.getClashInfo().then(function (data) {
                if (data && typeof data === "object")
                    info = data;
            }).catch(function () {}),
            Api.getClashMode().then(function (data) {
                if (typeof data === "string" && data.length > 0)
                    mode = data.toLowerCase();
            }).catch(function () {}),
            Api.mihomoGetVersion().then(function (data) {
                if (data && data.version)
                    version = String(data.version);
            }).catch(function () {}),
            Api.mihomoGetBaseConfig().then(function (data) {
                if (data && typeof data === "object") {
                    baseConfig = data;
                    if (data.mode)
                        mode = String(data.mode).toLowerCase();
                }
            }).catch(function () {}),
            Api.getRuntimeConfig().then(function (data) {
                runtimeConfig = data;
            }).catch(function () {}),
            Api.mihomoGetRules().then(function (data) {
                rules = (data && Array.isArray(data.rules)) ? data.rules : [];
            }).catch(function () {}),
            Api.mihomoGetRuleProviders().then(function (data) {
                ruleProviders = (data && data.providers) ? data.providers : {};
            }).catch(function () {})
        ]).then(function () {
            if (manual)
                Notice.success(I18n.t("kde.rules.refreshed"), I18n.t("kde.rules.ruleCount", { "count": ruleCount }));
        });
    }

    function setMode(nextMode: string): var {
        const normalized = nextMode.toLowerCase();
        if (normalized === mode || busy)
            return Promise.resolve();
        busy = true;
        return Api.patchClashMode(normalized).then(function () {
            mode = normalized;
            busy = false;
        }, function (err) {
            busy = false;
            Notice.error(I18n.t("settings.feedback.errors.clash.startFailed"), (err && err.detail) ? String(err.detail) : "");
        });
    }

    function patchConfig(fields: var): var {
        busy = true;
        return Api.patchClashConfig(fields).then(function () {
            return refresh();
        }).then(function () {
            busy = false;
        }, function (err) {
            busy = false;
            Notice.error(I18n.t("shared.feedback.validation.config.failed"), (err && err.detail) ? String(err.detail) : "");
            throw err;
        });
    }

    function updateRuleProvider(name: string): var {
        return Api.mihomoUpdateRuleProvider(name).then(function () {
            return refresh();
        }, function (err) {
            Notice.error(I18n.t("kde.rules.providers"), (err && err.detail) ? String(err.detail) : "");
        });
    }
}
