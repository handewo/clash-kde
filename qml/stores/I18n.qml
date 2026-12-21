// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick

import io.github.handewo.clash_kde

/**
 * UI localization singleton backed by Clash Verge Rev's bundled locales plus
 * `kde.json` overlays (the languages Clash Verge Rev offers, fallback to `en`
 * for missing keys). All user-visible text goes through here;
 * `scripts/i18n-check.py` verifies that every key resolves in every language
 * and that nothing uses `qsTr`.
 *
 * Every call to `t(key, vars)` reads `revision` so QML property bindings
 * automatically re-evaluate when the active language changes.
 */
QtObject {
    id: i18n

    // A bundled locale's name, whatever the configuration calls it ("zh-TW" is "zhtw").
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
        // Not `lang.length > 0`: Qt 6.10.1's QML compiler, which RHEL 10 ships, turns that into
        // code that crashes when it runs (Qt fixed it in 6.10.2). An empty string is falsy just the same.
        const next = Backend.normalizeLocale(lang ? lang : "en");
        language = next;
        _active = _parse(Backend.localeJson(next));
        revision++;
    }

    /** The colon of the active language: half-width in Latin scripts, full-width in CJK. */
    readonly property string colon: ["zh", "zhtw", "jp", "ko"].indexOf(language) >= 0 ? "：" : ":"

    /** The name of a core running mode as the backend reports it (`Sidecar`, `Service`, `NotRunning`). */
    function runMode(mode: string): string {
        switch (mode) {
        case "Sidecar":
            return t("kde.runMode.sidecar");
        case "Service":
            return t("kde.runMode.service");
        case "NotRunning":
            return t("kde.runMode.notRunning");
        default:
            return t("kde.runMode.unknown");
        }
    }

    /** The name of a privileged-service state as the backend reports it (`notInstalled`, `ready`, …). */
    function serviceState(state: string): string {
        const keys = {
            "unknown": "kde.serviceState.unknown",
            "notInstalled": "kde.serviceState.notInstalled",
            "ready": "kde.serviceState.ready",
            "versionMismatch": "kde.serviceState.versionMismatch",
            "unavailable": "kde.serviceState.unavailable"
        };
        return t(keys[state] || "kde.serviceState.unknown");
    }

    /**
     * A streaming-service check result. The checker reports English text with
     * an optional reason in parentheses; only the verdict is translated.
     */
    function unlockStatus(status: string): string {
        const s = String(status || "");
        if (s === "Yes" || s.startsWith("Yes ("))
            return t("kde.unlock.statusYes");
        if (s === "No" || s.startsWith("No ("))
            return t("kde.unlock.statusNo");
        if (s.startsWith("Failed"))
            return t("kde.unlock.statusFailed");
        if (s === "Soon")
            return t("kde.unlock.statusSoon");
        if (s === "Originals Only")
            return t("kde.unlock.statusOriginals");
        if (s === "Unsupported Country/Region")
            return t("kde.unlock.statusUnsupported");
        if (s === "Pending")
            return t("kde.unlock.statusPending");
        return s;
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
