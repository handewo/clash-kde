// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * In-app toast/banner notices and the Clash Verge Rev `NoticeStatus` dispatch
 * table (ported from `src/services/notice-handlers.ts`).
 */
QtObject {
    id: notice

    property int _nextId: 1
    property string _shownStartupError: ""
    property int _startupErrorReads: 0
    property int _settledStartupErrorRead: 0
    property int _shownOwnerNoticeId: -1

    /**
     * Current visible notices: array of `{ id, severity, text, detail }`.
     * Severity is one of `"info"`, `"success"`, `"warning"`, `"error"`.
     */
    property var items: []

    /** Optional navigation callback installed by `Main.qml`. */
    property var navigate: null

    /** Optional callback installed by `Main.qml` to open the Privileged Service dialog. */
    property var openServiceDialog: null

    function requestService(reason: string) {
        if (openServiceDialog)
            openServiceDialog(reason || "");
        else
            warning(I18n.t("kde.settings.serviceMode"), I18n.t("kde.toolbar.tunUnavailable"));
    }

    function push(severity: string, text: string, detail: string, timeoutMs: int): int {
        const id = _nextId++;
        const next = items.slice();
        next.push({
            "id": id,
            "severity": severity,
            "text": text,
            "detail": detail || ""
        });
        // Keep the overlay bounded so a storm of errors cannot cover the window.
        while (next.length > 4)
            next.shift();
        items = next;

        const duration = timeoutMs === undefined ? (severity === "error" ? 8000 : 4000) : timeoutMs;
        if (duration > 0)
            _scheduleDismiss(id, duration);
        return id;
    }

    function info(text: string, detail: string, timeoutMs: int): int {
        return push("info", text, detail || "", timeoutMs === undefined ? 4000 : timeoutMs);
    }

    function success(text: string, detail: string, timeoutMs: int): int {
        return push("success", text, detail || "", timeoutMs === undefined ? 3500 : timeoutMs);
    }

    function warning(text: string, detail: string, timeoutMs: int): int {
        return push("warning", text, detail || "", timeoutMs === undefined ? 6000 : timeoutMs);
    }

    function error(text: string, detail: string, timeoutMs: int): int {
        return push("error", text, detail || "", timeoutMs === undefined ? 8000 : timeoutMs);
    }

    function dismiss(id: int) {
        items = items.filter(function (item) {
            return item.id !== id;
        });
    }

    function forgetShownStartupError() {
        _shownStartupError = "";
        _settledStartupErrorRead = ++_startupErrorReads;
    }

    function _scheduleDismiss(id: int, delayMs: int) {
        const timer = _timerFactory.createObject(notice, {
            "interval": delayMs,
            "noticeId": id
        });
        if (timer)
            timer.start();
    }

    readonly property Component _timerFactory: Component {
        Timer {
            property int noticeId: -1
            repeat: false
            onTriggered: {
                notice.dismiss(noticeId);
                destroy();
            }
        }
    }

    function _go(pageId: string) {
        if (navigate)
            navigate(pageId);
    }

    /**
     * Handles a `verge://notice-message` payload `[status, message]`.
     * Covers every variant in `clash_core::core::notify::NoticeStatus`.
     */
    function handleNotice(status: string, msg: string) {
        const detail = msg || "";
        switch (status) {
        case "import_sub_url::ok":
            _go("profiles");
            success(qsTr("Subscription imported"), "");
            break;
        case "import_sub_url::error":
            _go("profiles");
            error(qsTr("Failed to import subscription"), detail);
            break;
        case "set_config::error":
            error(qsTr("Configuration update failed"), detail);
            break;
        case "core_start::error":
            _readCoreStartupError();
            break;
        case "service_core::repair_required":
            Api.takeServiceRepairNotice().then(function (pending) {
                if (pending) {
                    if (openServiceDialog)
                        openServiceDialog("serviceLocationRefused");
                    else
                        warning(qsTr("Privileged service requires repair"), qsTr("Reinstall the service from Settings to restore TUN mode."), 0);
                }
            }).catch(function () {});
            break;
        case "service_core::app_data_not_owned":
            Api.takeServiceOwnerNotice().then(function (command) {
                if (command) {
                    if (_shownOwnerNoticeId >= 0)
                        dismiss(_shownOwnerNoticeId);
                    _shownOwnerNoticeId = warning(qsTr("Application data directory is not owned by the current user"), String(command), 0);
                }
            }).catch(function () {});
            break;
        case "service_core::sidecar_fallback":
            Api.takeServiceFallbackNotice().then(function (fallback) {
                if (!fallback)
                    return;
                if (fallback.kind === "coreRejected")
                    warning(qsTr("Fell back to sidecar mode"), fallback.reason || "", 0);
                else if (fallback.kind === "notAutoStarted")
                    warning(qsTr("Privileged service is not running"), qsTr("Running in sidecar mode."), 6000);
                else
                    warning(qsTr("Running in sidecar mode"), "", 6000);
            }).catch(function () {});
            break;
        case "dns_override::auto_disabled":
            Api.takeDnsOverrideNotice().then(function (pending) {
                if (pending)
                    info(qsTr("DNS override was automatically disabled"), "");
            }).catch(function () {});
            break;
        case "enhance::discarded_keys":
            Api.takeDiscardedKeysNotice().then(function (keys) {
                if (keys)
                    warning(qsTr("Some profile keys were discarded during merge"), String(keys));
            }).catch(function () {});
            break;
        case "tun_mode::auto_disabled":
            info(qsTr("TUN mode was disabled because the privileged service is unavailable"), "");
            break;
        case "tun_mode::auto_disable_failed":
            error(qsTr("Failed to automatically disable TUN mode"), "");
            break;
        case "app_restart::core_stop_failed":
            error(qsTr("Restart cancelled: could not stop the proxy core"), detail);
            break;
        case "app_quit::core_stop_failed":
            error(qsTr("Quit cancelled: could not stop the proxy core"), detail);
            break;
        case "update_with_clash_proxy":
            success(qsTr("Updated via Clash proxy"), detail);
            break;
        case "update_failed_even_with_clash":
            error(qsTr("Update failed even with Clash proxy"), detail);
            break;
        case "reactivate_profiles::error":
            error(qsTr("Failed to reactivate profiles"), detail);
            break;
        case "update_failed":
            error(qsTr("Profile update failed"), detail);
            break;
        case "config_validate::boot_error":
            error(qsTr("Configuration boot validation failed"), detail);
            break;
        case "config_validate::error":
            error(qsTr("Configuration validation failed"), detail);
            break;
        case "config_validate::process_terminated":
            error(qsTr("Configuration validation process terminated unexpectedly"), "");
            break;
        case "config_validate::script_error":
            error(qsTr("Profile script error"), detail);
            break;
        case "config_validate::script_syntax_error":
            error(qsTr("Profile script syntax error"), detail);
            break;
        case "config_validate::script_missing_main":
            error(qsTr("Profile script is missing main()"), detail);
            break;
        case "config_validate::file_not_found":
            error(qsTr("Profile script file not found"), detail);
            break;
        case "config_validate::yaml_syntax_error":
            error(qsTr("YAML syntax error"), detail);
            break;
        case "config_validate::yaml_read_error":
            error(qsTr("Failed to read YAML file"), detail);
            break;
        case "config_validate::yaml_mapping_error":
            error(qsTr("YAML root must be a mapping"), detail);
            break;
        case "config_validate::merge_syntax_error":
            error(qsTr("Merge file syntax error"), detail);
            break;
        case "config_validate::merge_mapping_error":
            error(qsTr("Merge file root must be a mapping"), detail);
            break;
        case "config_core::change_success":
            success(qsTr("Switched core to %1").arg(detail), "");
            break;
        case "config_core::change_error":
            error(qsTr("Failed to switch core"), detail);
            break;
        case "mixed_port::fallback": {
            const parts = detail.split(",");
            if (parts.length >= 2)
                info(qsTr("Port %1 is in use; serving on %2 for this session").arg(parts[0]).arg(parts[1]), "");
            else
                info(qsTr("Mixed port fell back to an available port"), detail);
            break;
        }
        case "mixed_port::fallback_error":
            error(qsTr("Failed to fall back from occupied mixed port"), detail);
            break;
        default:
            console.warn("clash-kde: unhandled notice status:", status, detail);
            break;
        }
    }

    function _readCoreStartupError() {
        const read = ++_startupErrorReads;
        Api.getCoreStartupError().then(function (failure) {
            if (read < _settledStartupErrorRead)
                return;
            _settledStartupErrorRead = read;
            if (!failure) {
                _shownStartupError = "";
                return;
            }
            const key = (failure.kind || "") + ":" + (failure.detail || "");
            if (read === _settledStartupErrorRead && _shownStartupError !== key) {
                _shownStartupError = key;
                const title = failure.kind === "serviceCoreStopped"
                    ? qsTr("Service proxy core stopped")
                    : qsTr("Proxy core failed to start");
                error(title, failure.detail || "", 0);
            }
        }).catch(function () {});
    }
}
