// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * UI localization singleton backed by Clash Verge Rev's bundled locales plus
 * `kde.json` overlays (en + zh in M3, fallback to `en` for missing keys).
 *
 * Every call to `t(key, vars)` reads `revision` so QML property bindings
 * automatically re-evaluate when the active language changes.
 */
QtObject {
    id: i18n

    property string language: "en"
    property int revision: 0
    property var _fallback: null
    property var _active: null

    Component.onCompleted: {
        _fallback = _parse(Backend.localeJson("en"));
        _active = _fallback;
        if (VergeStore.language)
            setLanguage(VergeStore.language);
    }

    readonly property Connections _vergeSync: Connections {
        target: VergeStore
        function onLanguageChanged() {
            if (VergeStore.language && VergeStore.language !== i18n.language)
                i18n.setLanguage(VergeStore.language);
        }
    }

    function _parse(raw: string): var {
        try {
            return JSON.parse(raw);
        } catch (_ignored) {
            return {};
        }
    }

    function setLanguage(lang: string) {
        const next = lang && lang.length > 0 ? lang : "en";
        language = next;
        _active = _parse(Backend.localeJson(next));
        revision++;
    }

    function _lookup(tree: var, key: string): var {
        if (!tree || typeof tree !== "object")
            return undefined;
        const parts = key.split(".");
        let cursor = tree;
        for (let i = 0; i < parts.length; ++i) {
            if (cursor === null || cursor === undefined || typeof cursor !== "object")
                return undefined;
            cursor = cursor[parts[i]];
        }
        return typeof cursor === "string" ? cursor : undefined;
    }

    /**
     * Resolves a dot-separated translation key with optional `{{var}}` / `{var}`
     * interpolation. Reads `revision` so QML bindings update live on language
     * switch.
     */
    function t(key: string, vars: var): string {
        // Bind to `revision` so switching language refreshes all UI bindings.
        const _rev = revision;
        void _rev;

        let text = _lookup(_active, key);
        if (text === undefined)
            text = _lookup(_fallback, key);
        if (text === undefined)
            return key;

        if (vars && typeof vars === "object") {
            const keys = Object.keys(vars);
            for (let i = 0; i < keys.length; ++i) {
                const k = keys[i];
                const v = String(vars[k]);
                text = text.split("{{" + k + "}}").join(v);
                text = text.split("{" + k + "}").join(v);
            }
        }
        return text;
    }
}
