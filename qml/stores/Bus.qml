// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * Central event router from `Backend.backendEvent` into the QML stores.
 * Ported from Clash Verge Rev's `src/services/bus/create-bus-handlers.ts`.
 */
QtObject {
    id: bus

    property bool subscribed: false
    property string _lastProfileId: ""
    property real _lastProfileChangeTime: 0
    readonly property int _profileThrottleMs: 800

    readonly property Connections _connections: Connections {
        target: Backend

        function onBackendEvent(name: string, payloadJson: string) {
            let payload = null;
            if (payloadJson && payloadJson.length > 0) {
                try {
                    payload = JSON.parse(payloadJson);
                } catch (_ignored) {
                    payload = payloadJson;
                }
            }
            bus._dispatch(name, payload);
        }

        function onReadyChanged() {
            if (Backend.ready && !bus.subscribed)
                bus.onSubscribed();
        }
    }

    Component.onCompleted: {
        if (Backend.ready && !subscribed)
            onSubscribed();
    }

    function onSubscribed() {
        subscribed = true;
        RunState.refresh().then(function () {
            if (RunState.coreRunning)
                Traffic.start();
        });
        VergeStore.refresh();
        ProfilesStore.refresh();
        ClashStore.refresh();
        ProxyStore.refresh();
        RunState.refreshPendingFailures();

        // Drain any one-shot notices recorded before the UI subscribed.
        Notice.handleNotice("dns_override::auto_disabled", "");
        Notice.handleNotice("enhance::discarded_keys", "");
        Notice.handleNotice("service_core::sidecar_fallback", "");
        Notice.handleNotice("service_core::repair_required", "");
        Notice.handleNotice("service_core::app_data_not_owned", "");
        Notice.handleNotice("core_start::error", "");
    }

    function onWindowFocus() {
        if (subscribed)
            Notice.handleNotice("core_start::error", "");
    }

    function _handleProfileChanged(newProfileId: string) {
        const now = Date.now();
        if (_lastProfileId === newProfileId && (now - _lastProfileChangeTime) < _profileThrottleMs)
            return;
        _lastProfileId = newProfileId;
        _lastProfileChangeTime = now;
        ProfilesStore.refresh();
    }

    function _dispatch(name: string, payload: var) {
        switch (name) {
        case "clash://backend-ready":
            if (!subscribed)
                onSubscribed();
            break;
        case "verge://refresh-clash-config":
            ClashStore.refresh();
            ProxyStore.refresh();
            break;
        case "verge://refresh-verge-config":
            VergeStore.refresh();
            break;
        case "verge://refresh-profiles":
            ProfilesStore.refresh();
            break;
        case "profile-changed":
            _handleProfileChanged(payload ? String(payload) : "");
            break;
        case "verge://refresh-proxy-config":
            ProxyStore.refresh();
            break;
        case "verge://notice-message":
            if (Array.isArray(payload) && payload.length >= 2)
                Notice.handleNotice(String(payload[0]), String(payload[1]));
            break;
        case "verge://timer-updated":
            ProfilesStore.noteTimerTick(payload ? String(payload) : "");
            break;
        case "profile-update-started":
            if (payload && payload.uid)
                ProfilesStore.markUpdating(String(payload.uid), true);
            break;
        case "profile-update-completed":
            if (payload && payload.uid)
                ProfilesStore.markUpdating(String(payload.uid), false);
            ProfilesStore.refresh();
            break;
        case "verge://run-state-changed":
            RunState.applyState(payload);
            if (RunState.coreRunning) {
                Notice.forgetShownStartupError();
                Traffic.start();
            } else {
                Traffic.stop();
            }
            break;
        case "verge://pending-failures-changed":
            RunState.refreshPendingFailures();
            break;
        case "clash://unlock-item":
            if (payload && typeof payload === "object")
                UnlockStore.applyItem(payload);
            break;
        default:
            break;
        }
    }
}
