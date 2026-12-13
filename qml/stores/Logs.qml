// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * Core log buffer fed from `get_clash_logs` backfill plus mihomo's `/logs`
 * websocket stream (capped at 1000 entries).
 */
QtObject {
    id: store

    readonly property int maxEntries: 1000

    property var entries: []
    property bool paused: false
    property bool streaming: false
    property string streamLevel: "info" // "debug" | "info" | "warning" | "error"
    property string _streamId: ""
    property int _seq: 1
    property bool _backfilled: false

    function start(level: string) {
        const wanted = (level && level.length > 0) ? level : streamLevel;
        if (streaming && wanted === streamLevel)
            return;
        if (streaming)
            stop();
        streamLevel = wanted;

        if (!_backfilled) {
            _backfilled = true;
            backfill();
        }
        if (!RunState.coreRunning)
            return;

        streaming = true;
        Api.openStream("Logs", wanted, function (frames) {
            if (store.paused || frames.length === 0)
                return;
            const added = [];
            for (let i = 0; i < frames.length; ++i) {
                const f = frames[i];
                if (!f)
                    continue;
                if (typeof f === "object") {
                    added.push({
                        "seq": store._seq++,
                        "time": Qt.formatDateTime(new Date(), "yyyy-MM-dd hh:mm:ss"),
                        "level": store._normalizeLevel(String(f.type || "info")),
                        "payload": String(f.payload || "")
                    });
                } else {
                    added.push(store._parseLine(String(f)));
                }
            }
            if (added.length > 0)
                store._append(added);
        }, function () {
            store._streamId = "";
            store.streaming = false;
        }).then(function (id) {
            store._streamId = id;
        }, function () {
            store.streaming = false;
        });
    }

    function stop() {
        streaming = false;
        if (_streamId.length > 0) {
            Api.closeStream(_streamId);
            _streamId = "";
        }
    }

    function backfill(): var {
        return Api.getClashLogs().then(function (lines) {
            if (!Array.isArray(lines) || lines.length === 0)
                return;
            const parsed = [];
            for (let i = 0; i < lines.length; ++i)
                parsed.push(_parseLine(String(lines[i])));
            _append(parsed);
        }).catch(function () {});
    }

    function clear() {
        entries = [];
    }

    function togglePause() {
        paused = !paused;
    }

    function _normalizeLevel(raw: string): string {
        const lower = raw.trim().toLowerCase();
        if (lower === "warn")
            return "warning";
        return lower;
    }

    /**
     * Normalizes RFC3339 / ISO timestamps (e.g. `2026-12-13T09:06:11.118144654-05:00`)
     * into a compact fixed-width `yyyy-MM-dd hh:mm:ss` display string.
     */
    function _formatTimestamp(raw: string): string {
        const m = /(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2}:\d{2})/.exec(raw);
        if (m)
            return m[1] + " " + m[2];
        return raw.trim();
    }

    function _parseLine(raw: string): var {
        const m1 = /time="(.+?)"\s+level=(\S+)\s+msg="(.*)"/.exec(raw);
        if (m1) {
            return {
                "seq": _seq++,
                "time": _formatTimestamp(m1[1]),
                "level": _normalizeLevel(m1[2]),
                "payload": m1[3]
            };
        }
        const m2 = /^\[?(\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}:\d{2}[^\s\]]*)\]?\s+(debug|info|warn|warning|error)\s+(.*)$/i.exec(raw);
        if (m2) {
            return {
                "seq": _seq++,
                "time": _formatTimestamp(m2[1]),
                "level": _normalizeLevel(m2[2]),
                "payload": m2[3]
            };
        }
        return {
            "seq": _seq++,
            "time": Qt.formatDateTime(new Date(), "yyyy-MM-dd hh:mm:ss"),
            "level": "info",
            "payload": raw
        };
    }

    function _append(batch: var) {
        let next = entries.concat(batch);
        if (next.length > maxEntries)
            next = next.slice(next.length - maxEntries);
        entries = next;
    }
}
