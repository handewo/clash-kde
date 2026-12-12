// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * Live connection tracker fed from mihomo's `/connections` websocket stream.
 * Diffs each 1 Hz snapshot by connection `id` to track active vs recently
 * closed connections and per-connection speeds.
 */
QtObject {
    id: store

    readonly property int maxClosed: 500

    property var activeList: []
    property var closedList: []
    property real uploadTotal: 0
    property real downloadTotal: 0
    property bool paused: false
    property bool streaming: false

    property string _streamId: ""
    property var _prevMap: null

    Component.onCompleted: _prevMap = new Map()

    function _ensureMap() {
        if (!_prevMap)
            _prevMap = new Map();
    }

    function start() {
        if (streaming || !RunState.coreRunning)
            return;
        streaming = true;
        Api.openStream("Connections", null, function (frames) {
            if (store.paused || frames.length === 0)
                return;
            // Only the newest snapshot matters when frames batched.
            const latest = frames[frames.length - 1];
            if (latest && typeof latest === "object")
                store._applySnapshot(latest);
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

    function togglePause() {
        paused = !paused;
    }

    function clearClosed() {
        closedList = [];
    }

    function closeOne(connectionId: string): var {
        return Api.mihomoCloseConnection(connectionId).catch(function (err) {
            Notice.error(I18n.t("kde.connections.closeConnection"), (err && err.detail) ? String(err.detail) : "");
        });
    }

    function closeAll(): var {
        return Api.mihomoCloseAllConnections().catch(function (err) {
            Notice.error(I18n.t("kde.connections.closeAll"), (err && err.detail) ? String(err.detail) : "");
        });
    }

    function _normalize(raw: var, prev: var): var {
        const meta = (raw && raw.metadata && typeof raw.metadata === "object") ? raw.metadata : {};
        const host = meta.host && String(meta.host).length > 0
            ? String(meta.host)
            : (meta.destinationIP ? String(meta.destinationIP) : "");
        const dstPort = meta.destinationPort ? String(meta.destinationPort) : "";
        const displayHost = dstPort.length > 0 ? (host + ":" + dstPort) : host;
        const upload = Number(raw.upload || 0);
        const download = Number(raw.download || 0);
        const curUpload = prev ? Math.max(0, upload - prev.upload) : 0;
        const curDownload = prev ? Math.max(0, download - prev.download) : 0;
        const chains = Array.isArray(raw.chains) ? raw.chains : [];

        return {
            "id": String(raw.id || ""),
            "host": displayHost,
            "rawHost": host,
            "network": String(meta.network || "").toLowerCase(),
            "type": String(meta.type || ""),
            "source": (meta.sourceIP || "") + (meta.sourcePort ? (":" + meta.sourcePort) : ""),
            "destination": (meta.destinationIP || "") + (dstPort ? (":" + dstPort) : ""),
            "process": String(meta.process || ""),
            "processPath": String(meta.processPath || ""),
            "rule": String(raw.rule || ""),
            "rulePayload": String(raw.rulePayload || ""),
            "chains": chains,
            "chainsText": chains.slice().reverse().join(" → "),
            "upload": upload,
            "download": download,
            "curUpload": curUpload,
            "curDownload": curDownload,
            "start": String(raw.start || ""),
            "startMs": raw.start ? Date.parse(String(raw.start)) : 0
        };
    }

    function _applySnapshot(snap: var) {
        _ensureMap();
        uploadTotal = Number(snap.uploadTotal || 0);
        downloadTotal = Number(snap.downloadTotal || 0);
        const incoming = Array.isArray(snap.connections) ? snap.connections : [];

        const nextMap = new Map();
        const nextActive = [];
        for (let i = 0; i < incoming.length; ++i) {
            const raw = incoming[i];
            if (!raw || !raw.id)
                continue;
            const id = String(raw.id);
            const prev = _prevMap.get(id);
            const item = _normalize(raw, prev);
            nextMap.set(id, item);
            nextActive.push(item);
        }

        // Any previously active connection absent from this snapshot moved to closed.
        const newlyClosed = [];
        _prevMap.forEach(function (prevItem, id) {
            if (!nextMap.has(id)) {
                prevItem.curUpload = 0;
                prevItem.curDownload = 0;
                newlyClosed.push(prevItem);
            }
        });
        if (newlyClosed.length > 0) {
            let nextClosed = newlyClosed.concat(closedList);
            if (nextClosed.length > maxClosed)
                nextClosed = nextClosed.slice(0, maxClosed);
            closedList = nextClosed;
        }

        _prevMap = nextMap;
        activeList = nextActive;
    }
}
