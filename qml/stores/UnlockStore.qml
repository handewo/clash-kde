// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * Media & AI platform unlock checker store backed by `clash-verge-media-unlock`.
 */
QtObject {
    id: store

    property var items: []
    property bool checkingAll: false
    property var checkingNames: []

    function load(): var {
        if (items.length > 0)
            return Promise.resolve(items);
        return Api.getUnlockItems().then(function (list) {
            if (Array.isArray(list))
                items = list;
            return items;
        }).catch(function () {
            return [];
        });
    }

    function isChecking(name: string): bool {
        return checkingAll || (Array.isArray(checkingNames) && checkingNames.indexOf(name) >= 0);
    }

    function applyItem(updated: var) {
        if (!updated || !updated.name)
            return;
        const next = items.slice();
        let replaced = false;
        for (let i = 0; i < next.length; ++i) {
            if (next[i] && next[i].name === updated.name) {
                next[i] = updated;
                replaced = true;
                break;
            }
        }
        if (!replaced)
            next.push(updated);
        items = next;
    }

    function checkAll(): var {
        if (checkingAll)
            return Promise.resolve();
        checkingAll = true;
        return Api.checkMediaUnlock().then(function (list) {
            if (Array.isArray(list))
                items = list;
            checkingAll = false;
        }, function (err) {
            checkingAll = false;
            Notice.error(I18n.t("kde.nav.unlock"), (err && err.detail) ? String(err.detail) : "");
        });
    }

    function checkOne(name: string): var {
        if (!name || isChecking(name))
            return Promise.resolve();
        checkingNames = checkingNames.concat([name]);
        return Api.checkMediaUnlockItem(name).then(function (item) {
            applyItem(item);
            checkingNames = checkingNames.filter(function (n) { return n !== name; });
        }, function (err) {
            checkingNames = checkingNames.filter(function (n) { return n !== name; });
            Notice.error(name, (err && err.detail) ? String(err.detail) : "");
        });
    }
}
