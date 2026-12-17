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

    /**
     * Puts a notice up. `timeoutMs` is how long it stays; left out, it depends
     * on the severity; 0 keeps it up until it is dismissed.
     */
    function push(severity: string, text: string, detail: string, timeoutMs): int {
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

    // The time is left out of most calls. `timeoutMs` must not be declared
    // `int`: a typed parameter is 0 when the argument is missing, not
    // `undefined`, and 0 means the notice never goes away.
    function info(text: string, detail: string, timeoutMs): int {
        return push("info", text, detail || "", timeoutMs === undefined ? 4000 : timeoutMs);
    }

    function success(text: string, detail: string, timeoutMs): int {
        return push("success", text, detail || "", timeoutMs === undefined ? 3500 : timeoutMs);
    }

    function warning(text: string, detail: string, timeoutMs): int {
        return push("warning", text, detail || "", timeoutMs === undefined ? 6000 : timeoutMs);
    }

    function error(text: string, detail: string, timeoutMs): int {
        return push("error", text, detail || "", timeoutMs === undefined ? 8000 : timeoutMs);
    }

    /** Takes a notice down; one that is gone already is left alone, so that the list does not change for nothing. */
    function dismiss(id: int) {
        if (!items.some(function (item) { return item.id === id; }))
            return;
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
            success(I18n.t("kde.notice.subscriptionImported"), "");
            break;
        case "import_sub_url::error":
            _go("profiles");
            error(I18n.t("profiles.page.feedback.errors.importFailed"), detail);
            break;
        case "set_config::error":
            error(I18n.t("kde.notice.setConfigError"), detail);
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
                        warning(I18n.t("kde.notice.serviceRepairTitle"), I18n.t("kde.notice.serviceRepairDetail"), 0);
                }
            }).catch(function () {});
            break;
        case "service_core::app_data_not_owned":
            Api.takeServiceOwnerNotice().then(function (command) {
                if (command) {
                    if (_shownOwnerNoticeId >= 0)
                        dismiss(_shownOwnerNoticeId);
                    _shownOwnerNoticeId = warning(I18n.t("kde.notice.dataNotOwned"), String(command), 0);
                }
            }).catch(function () {});
            break;
        case "service_core::sidecar_fallback":
            Api.takeServiceFallbackNotice().then(function (fallback) {
                if (!fallback)
                    return;
                if (fallback.kind === "coreRejected")
                    warning(I18n.t("kde.notice.sidecarFallbackCoreRejected"), fallback.reason || "", 0);
                else if (fallback.kind === "notAutoStarted")
                    warning(I18n.t("kde.notice.serviceNotRunning"), I18n.t("kde.notice.serviceNotRunningDetail"), 6000);
                else
                    warning(I18n.t("kde.notice.sidecarMode"), "", 6000);
            }).catch(function () {});
            break;
        case "dns_override::auto_disabled":
            Api.takeDnsOverrideNotice().then(function (pending) {
                if (pending)
                    info(I18n.t("kde.notice.dnsOverrideDisabled"), "");
            }).catch(function () {});
            break;
        case "enhance::discarded_keys":
            Api.takeDiscardedKeysNotice().then(function (keys) {
                if (keys)
                    warning(I18n.t("kde.notice.discardedKeys"), String(keys));
            }).catch(function () {});
            break;
        case "tun_mode::auto_disabled":
            info(I18n.t("kde.notice.tunAutoDisabled"), "");
            break;
        case "tun_mode::auto_disable_failed":
            error(I18n.t("kde.notice.tunAutoDisableFailed"), "");
            break;
        case "app_restart::core_stop_failed":
            error(I18n.t("kde.notice.restartCoreStopFailed"), detail);
            break;
        case "app_quit::core_stop_failed":
            error(I18n.t("kde.notice.quitCoreStopFailed"), detail);
            break;
        case "update_with_clash_proxy":
            success(I18n.t("kde.notice.updatedViaClashProxy"), detail);
            break;
        case "update_failed_even_with_clash":
            error(I18n.t("kde.notice.updateFailedEvenWithClash"), detail);
            break;
        case "reactivate_profiles::error":
            error(I18n.t("kde.profiles.reloadFailed"), detail);
            break;
        case "update_failed":
            error(I18n.t("profiles.page.feedback.errors.updateFailed"), detail);
            break;
        case "config_validate::boot_error":
            error(I18n.t("kde.notice.validationBootError"), detail);
            break;
        case "config_validate::error":
            error(I18n.t("shared.feedback.validation.config.failed"), detail);
            break;
        case "config_validate::process_terminated":
            error(I18n.t("shared.feedback.validation.config.processTerminated"), "");
            break;
        case "config_validate::script_error":
            error(I18n.t("shared.feedback.validation.script.fileError"), detail);
            break;
        case "config_validate::script_syntax_error":
            error(I18n.t("shared.feedback.validation.script.syntaxError"), detail);
            break;
        case "config_validate::script_missing_main":
            error(I18n.t("shared.feedback.validation.script.missingMain"), detail);
            break;
        case "config_validate::file_not_found":
            error(I18n.t("shared.feedback.validation.script.fileNotFound"), detail);
            break;
        case "config_validate::yaml_syntax_error":
            error(I18n.t("shared.feedback.validation.yaml.syntaxError"), detail);
            break;
        case "config_validate::yaml_read_error":
            error(I18n.t("shared.feedback.validation.yaml.readError"), detail);
            break;
        case "config_validate::yaml_mapping_error":
            error(I18n.t("shared.feedback.validation.yaml.mappingError"), detail);
            break;
        case "config_validate::merge_syntax_error":
            error(I18n.t("shared.feedback.validation.merge.syntaxError"), detail);
            break;
        case "config_validate::merge_mapping_error":
            error(I18n.t("shared.feedback.validation.merge.mappingError"), detail);
            break;
        case "config_core::change_success":
            success(I18n.t("kde.core.switchedTo", { "name": detail }), "");
            break;
        case "config_core::change_error":
            error(I18n.t("kde.core.changeFailed"), detail);
            break;
        case "mixed_port::fallback": {
            const parts = detail.split(",");
            if (parts.length >= 2)
                info(I18n.t("kde.notice.mixedPortFallback", { "old": parts[0], "new": parts[1] }), "");
            else
                info(I18n.t("kde.notice.mixedPortFallbackGeneric"), detail);
            break;
        }
        case "mixed_port::fallback_error":
            error(I18n.t("kde.notice.mixedPortFallbackError"), detail);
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
                    ? I18n.t("kde.notice.serviceCoreStopped")
                    : I18n.t("kde.notice.coreStartFailed");
                error(title, failure.detail || "", 0);
            }
        }).catch(function () {});
    }
}
