// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * Subscription, local, and global-extension (`Merge`/`Script`) profiles state.
 */
QtObject {
    id: store

    property string current: ""
    property var items: []
    property var updatingUids: []
    property int timerVersion: 0
    property bool busy: false

    /** User-selectable profiles (remote/local), excluding merge/script items. */
    readonly property var selectableItems: {
        if (!Array.isArray(items))
            return [];
        return items.filter(function (item) {
            return item && (item.type === "remote" || item.type === "local");
        });
    }

    /** Global enhancement items (`Merge` and `Script`). */
    readonly property var enhancementItems: {
        if (!Array.isArray(items))
            return [];
        return items.filter(function (item) {
            return item && (item.uid === "Merge" || item.uid === "Script");
        });
    }

    readonly property var currentProfile: {
        if (!current || !Array.isArray(items))
            return null;
        for (let i = 0; i < items.length; ++i) {
            if (items[i] && items[i].uid === current)
                return items[i];
        }
        return null;
    }

    readonly property int currentSelectableIndex: {
        for (let i = 0; i < selectableItems.length; ++i) {
            if (selectableItems[i].uid === current)
                return i;
        }
        return -1;
    }

    function isUpdating(uid: string): bool {
        return Array.isArray(updatingUids) && updatingUids.indexOf(uid) >= 0;
    }

    function markUpdating(uid: string, active: bool) {
        const next = updatingUids.filter(function (u) { return u !== uid; });
        if (active)
            next.push(uid);
        updatingUids = next;
    }

    function noteTimerTick(_uid: string) {
        timerVersion++;
    }

    function refresh(): var {
        return Api.getProfiles().then(function (data) {
            if (!data || typeof data !== "object")
                return;
            current = data.current ? String(data.current) : "";
            items = Array.isArray(data.items) ? data.items : [];
        }).catch(function () {});
    }

    function select(uid: string): var {
        if (!uid || uid === current || busy)
            return Promise.resolve();
        busy = true;
        return Api.patchProfilesConfig(uid).then(function (outcome) {
            if (outcome && outcome.status === "invalid") {
                Notice.error(I18n.t("profiles.page.feedback.errors.switchFailed"), outcome.message || "");
            }
            return refresh();
        }).then(function () {
            busy = false;
        }, function (err) {
            busy = false;
            Notice.error(I18n.t("profiles.page.feedback.errors.switchFailed"), (err && err.detail) ? String(err.detail) : "");
        });
    }

    function importUrl(url: string): var {
        const trimmed = (url || "").trim();
        if (!/^https?:\/\//i.test(trimmed)) {
            Notice.error(I18n.t("profiles.page.feedback.errors.invalidUrl"), "");
            return Promise.reject({ "detail": "invalid URL" });
        }
        busy = true;

        function onSuccess(noticeKey: string): var {
            Notice.success(I18n.t(noticeKey), "");
            return refresh().then(function () {
                ClashStore.refresh();
                ProxyStore.refresh();
                busy = false;
            });
        }

        function onFail(err: var): var {
            busy = false;
            Notice.error(I18n.t("profiles.page.feedback.errors.importFailed"), (err && err.detail) ? String(err.detail) : "");
            throw err;
        }

        // 1. First try with system proxy (or direct if system proxy is off), matching CVR.
        return Api.importProfile(trimmed, { "with_proxy": true }).then(function () {
            return onSuccess("shared.feedback.notifications.importSubscriptionSuccess");
        }, function (initialErr) {
            const detail = (initialErr && initialErr.detail) ? String(initialErr.detail) : "";
            if (detail.toLowerCase().indexOf("legacy tls") >= 0)
                return onFail(initialErr);

            // 2. Retry through the running Clash core proxy (`self_proxy: true`), matching CVR.
            if (RunState.coreRunning) {
                return Api.importProfile(trimmed, { "with_proxy": false, "self_proxy": true }).then(function () {
                    return onSuccess("shared.feedback.notifications.importSubscriptionSuccess");
                }, function (retryErr) {
                    // 3. If system proxy was active on attempt 1, try direct as a last resort.
                    if (VergeStore.observedSystemProxyEnabled) {
                        return Api.importProfile(trimmed, { "with_proxy": false, "self_proxy": false }).then(function () {
                            return onSuccess("shared.feedback.notifications.importSubscriptionSuccess");
                        }, function () {
                            return onFail(retryErr);
                        });
                    }
                    return onFail(retryErr);
                });
            }

            if (VergeStore.observedSystemProxyEnabled) {
                return Api.importProfile(trimmed, { "with_proxy": false, "self_proxy": false }).then(function () {
                    return onSuccess("shared.feedback.notifications.importSubscriptionSuccess");
                }, function () {
                    return onFail(initialErr);
                });
            }

            return onFail(initialErr);
        });
    }

    function createItem(item: var, fileData: var): var {
        busy = true;
        return Api.createProfile(item, fileData).then(function () {
            return refresh().then(function () {
                ClashStore.refresh();
                ProxyStore.refresh();
            });
        }).then(function () {
            busy = false;
        }, function (err) {
            busy = false;
            Notice.error(I18n.t("profiles.page.feedback.errors.createFailed"), (err && err.detail) ? String(err.detail) : "");
            throw err;
        });
    }

    function patchItem(uid: string, patch: var): var {
        busy = true;
        return Api.patchProfile(uid, patch).then(function () {
            return refresh();
        }).then(function () {
            busy = false;
        }, function (err) {
            busy = false;
            Notice.error(I18n.t("profiles.page.feedback.errors.updateFailed"), (err && err.detail) ? String(err.detail) : "");
            throw err;
        });
    }

    function deleteItem(uid: string): var {
        busy = true;
        return Api.deleteProfile(uid).then(function () {
            return refresh();
        }).then(function () {
            busy = false;
        }, function (err) {
            busy = false;
            Notice.error(I18n.t("profiles.page.feedback.errors.deleteFailed"), (err && err.detail) ? String(err.detail) : "");
            throw err;
        });
    }

    function reorder(activeId: string, overId: string): var {
        return Api.reorderProfile(activeId, overId).then(function () {
            return refresh();
        }, function (err) {
            Notice.error(I18n.t("profiles.page.feedback.errors.reorderFailed"), (err && err.detail) ? String(err.detail) : "");
        });
    }

    function updateOne(uid: string, name: string): var {
        if (!uid || isUpdating(uid))
            return Promise.resolve();
        markUpdating(uid, true);
        return Api.updateProfile(uid, null).then(function () {
            Notice.success(I18n.t("profiles.page.actions.updateAll"), name || uid);
            return refresh();
        }).then(function () {
            markUpdating(uid, false);
        }, function (err) {
            markUpdating(uid, false);
            Notice.error(I18n.t("profiles.page.feedback.errors.updateFailed"), (err && err.detail) ? String(err.detail) : "");
        });
    }

    function updateCurrent(): var {
        if (!currentProfile || currentProfile.type !== "remote")
            return Promise.resolve();
        return updateOne(current, currentProfile.name || current);
    }

    function updateAll(): var {
        const remotes = selectableItems.filter(function (item) {
            return item && item.type === "remote" && item.uid;
        });
        let chain = Promise.resolve();
        for (let i = 0; i < remotes.length; ++i) {
            const p = remotes[i];
            chain = chain.then(function () {
                return updateOne(String(p.uid), String(p.name || p.uid));
            });
        }
        return chain;
    }

    function reactivate(): var {
        busy = true;
        return Api.enhanceProfiles().then(function (outcome) {
            busy = false;
            if (outcome && outcome.status === "valid")
                Notice.success(I18n.t("kde.profiles.validationValid"), "");
            else if (outcome && outcome.status === "invalid")
                Notice.error(I18n.t("profiles.page.feedback.errors.enhanceFailed"), outcome.message || "");
            return outcome;
        }, function (err) {
            busy = false;
            Notice.error(I18n.t("profiles.page.feedback.errors.enhanceFailed"), (err && err.detail) ? String(err.detail) : "");
        });
    }
}
