// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * Core running mode, privileged service health, and pending failure snapshots.
 */
QtObject {
    id: store

    property string mode: "NotRunning"
    property string service: "unknown"
    property string serviceUnavailableReason: ""
    property bool isAdmin: false
    property bool opInFlight: false
    property bool serviceUsable: false
    property bool tunCapable: false
    property bool serviceNeedsAttention: false
    property var pendingFailures: []

    readonly property bool coreRunning: mode === "Sidecar" || mode === "Service"

    function applyState(payload: var) {
        if (!payload || typeof payload !== "object")
            return;
        if (payload.mode !== undefined)
            mode = String(payload.mode);
        if (payload.service !== undefined)
            service = String(payload.service);
        serviceUnavailableReason = payload.serviceUnavailableReason ? String(payload.serviceUnavailableReason) : "";
        isAdmin = Boolean(payload.isAdmin);
        opInFlight = Boolean(payload.opInFlight);
        serviceUsable = Boolean(payload.serviceUsable);
        tunCapable = Boolean(payload.tunCapable);
        serviceNeedsAttention = Boolean(payload.serviceNeedsAttention);
    }

    function refresh(): var {
        return Api.getRuntimeState().then(function (data) {
            applyState(data);
        }).catch(function () {});
    }

    function refreshPendingFailures(): var {
        return Api.getPendingFailures().then(function (list) {
            pendingFailures = Array.isArray(list) ? list : [];
        }).catch(function () {});
    }
}
