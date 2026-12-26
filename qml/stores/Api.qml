// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * JSON-RPC and stream transport over the CXX-Qt `Backend` singleton.
 *
 * Every command uses its snake_case Rust function name from `clash_core::api`.
 * Pending calls live in a JS Map (not a plain `{}` in a QML `var`, which Qt
 * would coerce to a QObject).
 */
QtObject {
    id: api

    property int _nextId: 1
    property var _pending: null
    property var _streams: null
    property var _earlyFrames: null

    Component.onCompleted: {
        _pending = new Map();
        _streams = new Map();
        _earlyFrames = new Map();
    }

    function _ensureMaps() {
        if (!_pending)
            _pending = new Map();
        if (!_streams)
            _streams = new Map();
        if (!_earlyFrames)
            _earlyFrames = new Map();
    }

    readonly property Connections _backendConnections: Connections {
        target: Backend

        function onReply(id: int, ok: bool, result: string, error: string) {
            api._ensureMaps();
            const entry = api._pending.get(id);
            if (!entry)
                return;
            api._pending.delete(id);
            if (ok) {
                let parsed = null;
                try {
                    parsed = result.length > 0 ? JSON.parse(result) : null;
                } catch (parseErr) {
                    entry.reject({
                        "detail": "Failed to parse backend reply: " + String(parseErr)
                    });
                    return;
                }
                entry.resolve(parsed);
            } else {
                let failure = {
                    "detail": error
                };
                try {
                    const parsedErr = JSON.parse(error);
                    if (parsedErr && typeof parsedErr === "object")
                        failure = parsedErr;
                } catch (_ignored) {}
                entry.reject(failure);
            }
        }

        function onStreamMessage(id: string, payload: string) {
            api._ensureMaps();
            let frames = [];
            try {
                frames = JSON.parse(payload);
            } catch (_ignored) {
                return;
            }
            if (!Array.isArray(frames) || frames.length === 0)
                return;
            const stream = api._streams.get(id);
            if (!stream || !stream.onFrames) {
                // Frames can arrive before `mihomo_stream_open`'s reply registers
                // the callback; hold a small buffer until `openStream` claims it.
                const queued = api._earlyFrames.get(id) || [];
                const merged = queued.concat(frames);
                api._earlyFrames.set(id, merged.length > 50 ? merged.slice(merged.length - 50) : merged);
                return;
            }
            stream.onFrames(frames);
        }

        function onStreamClosed(id: string, reason: string) {
            api._ensureMaps();
            api._earlyFrames.delete(id);
            const stream = api._streams.get(id);
            if (!stream)
                return;
            api._streams.delete(id);
            if (stream.onClosed)
                stream.onClosed(reason);
        }
    }

    /**
     * Calls a backend command by name and returns a Promise-like handle
     * (`onSuccess`, `onError` callbacks, or JS Promise).
     */
    function invoke(command: string, args: var): var {
        _ensureMaps();
        const id = _nextId++;
        const payload = (args === undefined || args === null) ? "{}" : JSON.stringify(args);
        return new Promise(function (resolve, reject) {
            _pending.set(id, {
                "resolve": resolve,
                "reject": reject
            });
            Backend.call(id, command, payload);
        });
    }

    /**
     * Opens a mihomo websocket stream (`Traffic`, `Memory`, `Connections`,
     * `ConnectionsCount`, `Logs`). Returns a Promise resolving to the stream
     * UUID string.
     */
    function openStream(kind: string, level: var, onFrames: var, onClosed: var): var {
        _ensureMaps();
        const params = {
            "kind": kind
        };
        if (level !== undefined && level !== null && level !== "")
            params.level = level;
        return invoke("mihomo_stream_open", params).then(function (rawId) {
            const id = String(rawId || "");
            _streams.set(id, {
                "onFrames": onFrames,
                "onClosed": onClosed
            });
            const early = _earlyFrames.get(id);
            if (early && early.length > 0) {
                _earlyFrames.delete(id);
                if (onFrames)
                    onFrames(early);
            }
            return id;
        });
    }

    function closeStream(id: string) {
        _ensureMaps();
        if (!id || id.length === 0)
            return;
        _streams.delete(id);
        _earlyFrames.delete(id);
        Backend.streamClose(id);
    }

    // ---- Verge config & system proxy ----
    function getVergeConfig(): var { return invoke("get_verge_config", {}); }
    function patchVergeConfig(payload: var): var { return invoke("patch_verge_config", { "payload": payload }); }
    function getSystemProxy(): var { return invoke("get_sys_proxy", {}); }
    function getAutoProxy(): var { return invoke("get_auto_proxy", {}); }

    // ---- Clash / mihomo config & state ----
    function getClashInfo(): var { return invoke("get_clash_info", {}); }
    function getClashMode(): var { return invoke("get_clash_mode", {}); }
    function patchClashMode(mode: string): var { return invoke("patch_clash_mode", { "payload": mode }); }
    function patchClashConfig(payload: var): var { return invoke("patch_clash_config", { "payload": payload }); }
    function getRuntimeConfig(): var { return invoke("get_runtime_config", {}); }
    function getRuntimeYaml(): var { return invoke("get_runtime_yaml", {}); }
    function getRuntimeLogs(): var { return invoke("get_runtime_logs", {}); }
    function getClashLogs(): var { return invoke("get_clash_logs", {}); }
    function restartCore(): var { return invoke("restart_core", {}); }
    function copyClashEnv(): var { return invoke("copy_clash_env", {}); }

    // ---- Run state & startup notices ----
    function getRuntimeState(): var { return invoke("get_runtime_state", {}); }
    function getPendingFailures(): var { return invoke("get_pending_failures", {}); }
    function getCoreStartupError(): var { return invoke("get_core_startup_error", {}); }
    function getSidecarFailure(): var { return invoke("get_sidecar_failure", {}); }
    function takeDnsOverrideNotice(): var { return invoke("take_dns_override_notice", {}); }
    function takeDiscardedKeysNotice(): var { return invoke("take_discarded_keys_notice", {}); }
    function takeServiceFallbackNotice(): var { return invoke("take_service_fallback_notice", {}); }
    function takeServiceOwnerNotice(): var { return invoke("take_service_owner_notice", {}); }
    function takeServiceRepairNotice(): var { return invoke("take_service_repair_notice", {}); }

    // ---- Profiles ----
    function getProfiles(): var { return invoke("get_profiles", {}); }
    function patchProfilesConfig(current: string): var {
        return invoke("patch_profiles_config", { "profiles": { "current": current } });
    }
    function importProfile(url: string, option: var): var {
        return invoke("import_profile", { "url": url, "option": option || { "with_proxy": true } });
    }
    function createProfile(item: var, fileData: var): var {
        return invoke("create_profile", { "item": item, "file_data": fileData === undefined ? null : fileData });
    }
    function updateProfile(index: string, option: var): var {
        return invoke("update_profile", { "index": index, "option": option === undefined ? null : option });
    }
    function deleteProfile(index: string): var { return invoke("delete_profile", { "index": index }); }
    function reorderProfile(activeId: string, overId: string): var {
        return invoke("reorder_profile", { "active_id": activeId, "over_id": overId });
    }
    function patchProfile(index: string, profile: var): var {
        return invoke("patch_profile", { "index": index, "profile": profile });
    }
    function readProfileFile(index: string): var { return invoke("read_profile_file", { "index": index }); }
    function viewProfile(index: string): var { return invoke("view_profile", { "index": index }); }
    function saveProfileFile(index: string, fileData: string): var {
        return invoke("save_profile_file", { "index": index, "file_data": fileData });
    }
    function enhanceProfiles(): var { return invoke("enhance_profiles", {}); }

    // ---- Proxies ----
    function getProxyView(): var { return invoke("get_proxy_view", {}); }
    function switchProxyNode(groupName: string, proxyName: string, unfix: bool): var {
        return invoke("switch_proxy_node", {
            "group_name": groupName,
            "proxy_name": proxyName,
            "unfix": unfix
        });
    }
    function recordSelectedNode(groupName: string, node: string): var {
        return invoke("record_selected_node", { "group_name": groupName, "node": node });
    }
    function testDelay(url: string): var { return invoke("test_delay", { "url": url }); }

    // ---- Mihomo REST API ----
    function mihomoGetVersion(): var { return invoke("mihomo_get_version", {}); }
    function mihomoGetBaseConfig(): var { return invoke("mihomo_get_base_config", {}); }
    function mihomoGetRules(): var { return invoke("mihomo_get_rules", {}); }
    function mihomoGetRuleProviders(): var { return invoke("mihomo_get_rule_providers", {}); }
    function mihomoUpdateGeo(): var { return invoke("mihomo_update_geo", {}); }
    function mihomoUpdateProxyProvider(name: string): var {
        return invoke("mihomo_update_proxy_provider", { "provider_name": name });
    }
    function mihomoUpdateRuleProvider(name: string): var {
        return invoke("mihomo_update_rule_provider", { "provider_name": name });
    }
    function mihomoCloseConnection(connectionId: string): var {
        return invoke("mihomo_close_connection", { "connection_id": connectionId });
    }
    function mihomoCloseAllConnections(): var { return invoke("mihomo_close_all_connections", {}); }
    function mihomoDelayProxyByName(proxyName: string, testUrl: string, timeout: int): var {
        return invoke("mihomo_delay_proxy_by_name", {
            "proxy_name": proxyName,
            "test_url": testUrl,
            "timeout": timeout
        });
    }

    // ---- App / system ----
    function getSystemInfo(): var { return invoke("get_system_info", {}); }
    function getAppUptime(): var { return invoke("get_app_uptime", {}); }
    function getAppDir(): var { return invoke("get_app_dir", {}); }
    function openAppDir(): var { return invoke("open_app_dir", {}); }
    function openCoreDir(): var { return invoke("open_core_dir", {}); }
    function openLogsDir(): var { return invoke("open_logs_dir", {}); }
    function exportDiagnosticInfo(): var { return invoke("export_diagnostic_info", {}); }
    function exitApp(): var { return invoke("exit_app", {}); }
    function restartApp(): var { return invoke("restart_app", {}); }

    // ---- Service, DNS, Ports, Core, Interfaces ----
    function installService(): var { return invoke("install_service", {}); }
    function uninstallService(): var { return invoke("uninstall_service", {}); }
    function reinstallService(): var { return invoke("reinstall_service", {}); }
    function repairService(): var { return invoke("repair_service", {}); }
    function continueWithSidecar(): var { return invoke("continue_with_sidecar", {}); }
    function probeListener(probe: var): var { return invoke("probe_listener", { "probe": probe }); }
    function saveProxyPorts(settings: var): var { return invoke("save_proxy_ports", { "settings": settings }); }
    function getDnsConfigContent(): var { return invoke("get_dns_config_content", {}); }
    /** Writes the DNS overwrite file as typed, when the core takes it; with `apply`, puts it in force at once. */
    function saveDnsConfigFile(fileData: string, apply: bool): var {
        return invoke("save_dns_config_file", { "file_data": fileData, "apply": apply });
    }
    /** Hands the DNS overwrite file to the program the system opens such files with. */
    function viewDnsConfig(): var { return invoke("view_dns_config", {}); }
    function applyDnsConfig(apply: bool): var { return invoke("apply_dns_config", { "apply": apply }); }
    function setDnsOverride(profileUid: string, enabled: bool, confirmation: var): var {
        return invoke("set_dns_override", {
            "profile_uid": profileUid,
            "enabled": enabled,
            "confirmation": confirmation === undefined ? null : confirmation
        });
    }
    function changeClashCore(coreName: string): var { return invoke("change_clash_core", { "clash_core": coreName }); }
    function upgradeClashCore(force: bool): var { return invoke("upgrade_clash_core", { "force": force }); }
    function getNetworkInterfacesInfo(): var { return invoke("get_network_interfaces_info", {}); }

    // ---- Backup & WebDAV ----
    function createLocalBackup(): var { return invoke("create_local_backup", {}); }
    function listLocalBackup(): var { return invoke("list_local_backup", {}); }
    function deleteLocalBackup(filename: string): var { return invoke("delete_local_backup", { "filename": filename }); }
    function restoreLocalBackup(filename: string): var { return invoke("restore_local_backup", { "filename": filename }); }
    function importLocalBackup(source: string): var { return invoke("import_local_backup", { "source": source }); }
    function exportLocalBackup(filename: string, destination: string): var {
        return invoke("export_local_backup", { "filename": filename, "destination": destination });
    }
    function saveWebdavConfig(url: string, username: string, password: string): var {
        return invoke("save_webdav_config", { "url": url, "username": username, "password": password });
    }
    function listWebdavBackup(): var { return invoke("list_webdav_backup", {}); }
    function createWebdavBackup(): var { return invoke("create_webdav_backup", {}); }
    function restoreWebdavBackup(filename: string): var { return invoke("restore_webdav_backup", { "filename": filename }); }
    function deleteWebdavBackup(filename: string): var { return invoke("delete_webdav_backup", { "filename": filename }); }

    // ---- M4 Unlock, Tools, Chain, Migration ----
    function getUnlockItems(): var { return invoke("get_unlock_items", {}); }
    function checkMediaUnlock(): var { return invoke("check_media_unlock", {}); }
    function checkMediaUnlockItem(name: string): var { return invoke("check_media_unlock_item", { "name": name }); }
    function getIpInfo(): var { return invoke("get_ip_info", {}); }
    function detectClashVergeRevData(sourceDir: var): var {
        return invoke("detect_clash_verge_rev_data", { "source_dir": sourceDir === undefined ? null : sourceDir });
    }
    function importFromClashVergeRev(sourceDir: var): var {
        return invoke("import_from_clash_verge_rev", { "source_dir": sourceDir === undefined ? null : sourceDir });
    }
    function parseShareLinks(text: string): var { return invoke("parse_share_links", { "text": text }); }
    function encodeQrSvg(content: string): var { return invoke("encode_qr_svg", { "content": content }); }
    function importDeepLink(url: string): var { return invoke("import_deep_link", { "url": url }); }
    function getRuntimeProxyChainConfig(exitNode: string): var {
        return invoke("get_runtime_proxy_chain_config", { "proxy_chain_exit_node": exitNode });
    }
    function updateProxyChainConfigInRuntime(chainConfig: var): var {
        return invoke("update_proxy_chain_config_in_runtime", {
            "proxy_chain_config": chainConfig === undefined ? null : chainConfig
        });
    }
}
