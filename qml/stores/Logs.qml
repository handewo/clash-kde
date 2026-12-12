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
                        "time": Qt.formatTime(new Date(), "hh:mm:ss"),
                        "level": String(f.type || "info").toLowerCase(),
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

    function _parseLine(raw: string): var {
        const m1 = /time="(.+?)"\s+level=(\S+)\s+msg="(.*)"/.exec(raw);
        if (m1) {
            return {
                "seq": _seq++,
                "time": m1[1],
                "level": m1[2].toLowerCase(),
                "payload": m1[3]
            };
        }
        const m2 = /^(\S+)\s+(debug|info|warn|warning|error)\s+(.*)$/i.exec(raw);
        if (m2) {
            let lvl = m2[2].toLowerCase();
            if (lvl === "warn")
                lvl = "warning";
            return {
                "seq": _seq++,
                "time": m2[1],
                "level": lvl,
                "payload": m2[3]
            };
        }
        return {
            "seq": _seq++,
            "time": Qt.formatTime(new Date(), "hh:mm:ss"),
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
