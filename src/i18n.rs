// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Bundled UI locales (Clash Verge Rev's 14 locales plus `kde.json` overlays).

include!(concat!(env!("OUT_DIR"), "/locales_index.rs"));

/// Normalizes a locale tag (such as `"zh-CN"`, `"zh_TW"`, `"en-US"`) to one of
/// the bundled locale directory names.
#[must_use]
pub fn normalize_locale(tag: &str) -> &'static str {
    let lower = tag.trim().to_ascii_lowercase();
    if lower == "zhtw" || lower.starts_with("zh-tw") || lower.starts_with("zh_tw") || lower.starts_with("zh-hk") {
        return "zhtw";
    }
    if lower.starts_with("zh") {
        return "zh";
    }
    if lower.starts_with("ja") || lower == "jp" {
        return "jp";
    }
    let primary = lower.split(['-', '_']).next().unwrap_or("en");
    AVAILABLE_LOCALES
        .iter()
        .copied()
        .find(|&code| code == primary)
        .unwrap_or("en")
}

#[cfg(test)]
mod tests {
    use super::{AVAILABLE_LOCALES, locale_json, normalize_locale};

    #[test]
    fn bundled_en_and_zh_locales_are_valid_json() {
        for code in ["en", "zh"] {
            assert!(AVAILABLE_LOCALES.contains(&code));
            let parsed: serde_json::Value =
                serde_json::from_str(locale_json(code)).expect("bundled locale JSON parses");
            assert!(parsed.get("kde").is_some(), "{code} missing kde namespace");
            assert!(parsed.get("proxies").is_some(), "{code} missing proxies namespace");
        }
    }

    #[test]
    fn locale_tags_normalize() {
        assert_eq!(normalize_locale("zh-CN"), "zh");
        assert_eq!(normalize_locale("zh-TW"), "zhtw");
        assert_eq!(normalize_locale("en_US"), "en");
        assert_eq!(normalize_locale("ja-JP"), "jp");
        assert_eq!(normalize_locale("xx-UNKNOWN"), "en");
    }
}
