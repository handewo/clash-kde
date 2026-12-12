// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * Live traffic, memory, and connection-count telemetry fed from mihomo
 * websocket streams, with a 10-minute ring buffer for the sidebar sparkline
 * and traffic popover.
 */
QtObject {
    id: store

    readonly property int maxSamples: 600 // 10 minutes at 1 Hz

    property real up: 0
    property real down: 0
    property real upTotal: 0
    property real downTotal: 0
    property real memory: 0
    property int activeConnections: 0

    /** Displayed window in the traffic popover: 1, 5, or 10 minutes. */
    property int windowMinutes: 1

    property var _upSamples: []
    property var _downSamples: []

    property string _trafficStreamId: ""
    property string _memoryStreamId: ""
    property string _connectionsStreamId: ""
    property bool _started: false

    readonly property var sparklineUp: _sliceLast(60, _upSamples)
    readonly property var sparklineDown: _sliceLast(60, _downSamples)
    readonly property var windowUp: _sliceLast(windowMinutes * 60, _upSamples)
    readonly property var windowDown: _sliceLast(windowMinutes * 60, _downSamples)

    Component.onCompleted: {
        // Seed a flat baseline so QuickCharts always has at least two points.
        const zeros = [];
        for (let i = 0; i < 60; ++i)
            zeros.push(0);
        _upSamples = zeros.slice();
        _downSamples = zeros.slice();
    }

    function _sliceLast(count: int, arr: var): var {
        if (!Array.isArray(arr) || arr.length === 0)
            return [0, 0];
        if (arr.length <= count)
            return arr;
        return arr.slice(arr.length - count);
    }

    function _pushSample(upRate: real, downRate: real) {
        const nextUp = _upSamples.slice();
        const nextDown = _downSamples.slice();
        nextUp.push(upRate);
        nextDown.push(downRate);
        if (nextUp.length > maxSamples)
            nextUp.shift();
        if (nextDown.length > maxSamples)
            nextDown.shift();
        _upSamples = nextUp;
        _downSamples = nextDown;
    }

    function start() {
        if (_started || !RunState.coreRunning)
            return;
        _started = true;

        Api.openStream("Traffic", null, function (frames) {
            for (let i = 0; i < frames.length; ++i) {
                const f = frames[i];
                if (!f || typeof f !== "object")
                    continue;
                const u = Number(f.up || 0);
                const d = Number(f.down || 0);
                up = u;
                down = d;
                upTotal += u;
                downTotal += d;
                _pushSample(u, d);
            }
        }, function () {
            _trafficStreamId = "";
            _started = false;
        }).then(function (id) {
            _trafficStreamId = id;
        }).catch(function () {
            _started = false;
        });

        Api.openStream("Memory", null, function (frames) {
            if (frames.length > 0) {
                const last = frames[frames.length - 1];
                if (last && typeof last === "object")
                    memory = Number(last.inuse || 0);
            }
        }, function () {
            _memoryStreamId = "";
        }).then(function (id) {
            _memoryStreamId = id;
        }).catch(function () {});

        Api.openStream("ConnectionsCount", null, function (frames) {
            if (frames.length > 0) {
                const last = frames[frames.length - 1];
                if (last && typeof last === "object") {
                    activeConnections = Number(last.count || 0);
                    if (last.uploadTotal !== undefined)
                        upTotal = Number(last.uploadTotal);
                    if (last.downloadTotal !== undefined)
                        downTotal = Number(last.downloadTotal);
                }
            }
        }, function () {
            _connectionsStreamId = "";
        }).then(function (id) {
            _connectionsStreamId = id;
        }).catch(function () {});
    }

    function stop() {
        _started = false;
        if (_trafficStreamId.length > 0) {
            Api.closeStream(_trafficStreamId);
            _trafficStreamId = "";
        }
        if (_memoryStreamId.length > 0) {
            Api.closeStream(_memoryStreamId);
            _memoryStreamId = "";
        }
        if (_connectionsStreamId.length > 0) {
            Api.closeStream(_connectionsStreamId);
            _connectionsStreamId = "";
        }
        up = 0;
        down = 0;
        memory = 0;
        activeConnections = 0;
    }

    function formatBytes(bytes: real): string {
        const value = Math.max(0, Number(bytes || 0));
        if (value < 1024)
            return Math.round(value) + " B";
        if (value < 1024 * 1024)
            return (value / 1024).toFixed(1) + " KiB";
        if (value < 1024 * 1024 * 1024)
            return (value / (1024 * 1024)).toFixed(1) + " MiB";
        return (value / (1024 * 1024 * 1024)).toFixed(2) + " GiB";
    }

    function formatRate(bytesPerSec: real): string {
        return formatBytes(bytesPerSec) + "/s";
    }
}
