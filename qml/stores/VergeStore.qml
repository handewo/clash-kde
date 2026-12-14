// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * Verge configuration (`verge.yaml`) plus observed system-proxy and auto-proxy
 * status.
 */
QtObject {
    id: store

    property var config: ({})
    property var systemProxy: ({
        "enable": false,
        "server": "",
        "bypass": ""
    })
    property var autoProxy: ({
        "enable": false,
        "url": ""
    })
    property bool loading: false
    property bool busy: false

    readonly property bool systemProxyEnabled: Boolean(config && config.enable_system_proxy)
    readonly property bool observedSystemProxyEnabled: Boolean(systemProxy && systemProxy.enable)
    readonly property bool tunEnabled: Boolean(config && config.enable_tun_mode)
    readonly property string clashCore: (config && config.clash_core) ? String(config.clash_core) : "verge-mihomo"
    readonly property string language: (config && config.language) ? String(config.language) : "en"
    readonly property string themeMode: (config && config.theme_mode) ? String(config.theme_mode) : "system"
    readonly property bool liteMode: Boolean(config && config.enable_auto_light_weight_mode)
    readonly property bool enableGroupIcon: config && config.enable_group_icon !== undefined ? Boolean(config.enable_group_icon) : true

    onThemeModeChanged: Backend.setColorScheme(themeMode)

    function setTunMode(enabled: bool): var {
        if (enabled && !RunState.tunCapable) {
            Notice.requestService("tun");
            return Promise.resolve();
        }
        return patch({
            "enable_tun_mode": enabled
        });
    }

    function refresh(): var {
        loading = true;
        return Promise.all([
            Api.getVergeConfig().then(function (data) {
                if (data && typeof data === "object")
                    config = data;
            }),
            Api.getSystemProxy().then(function (data) {
                if (data && typeof data === "object")
                    systemProxy = data;
            }).catch(function () {}),
            Api.getAutoProxy().then(function (data) {
                if (data && typeof data === "object")
                    autoProxy = data;
            }).catch(function () {})
        ]).then(function () {
            loading = false;
        }, function () {
            loading = false;
        });
    }

    function patch(fields: var): var {
        busy = true;
        return Api.patchVergeConfig(fields).then(function () {
            return refresh();
        }).then(function (result) {
            busy = false;
            return result;
        }, function (err) {
            busy = false;
            Notice.error(I18n.t("kde.notice.settingsUpdateFailed"), (err && err.detail) ? String(err.detail) : "");
            throw err;
        });
    }

    function setSystemProxy(enabled: bool): var {
        return patch({
            "enable_system_proxy": enabled
        });
    }
}
