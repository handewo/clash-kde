// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Bundled UI locales (Clash Verge Rev's 14 locales plus `kde.json` overlays).

include!(concat!(env!("OUT_DIR"), "/locales_index.rs"));

/// The language setting that follows the system: whatever language the
/// system's locale names, as Clash Verge Rev's i18n finds it.
pub const FOLLOW_SYSTEM: &str = "auto";

/// Normalizes a locale tag (such as `"zh-CN"`, `"zh_TW"`, `"en-US"`) to one of
/// the bundled locale directory names. [`FOLLOW_SYSTEM`] gives the language of
/// the system.
#[must_use]
pub fn normalize_locale(tag: &str) -> &'static str {
    let lower = tag.trim().to_ascii_lowercase();
    if lower == FOLLOW_SYSTEM {
        return bundled_locale(&clash_core::platform_info::system_language().to_ascii_lowercase());
    }
    bundled_locale(&lower)
}

/// The bundled locale a lower-cased locale tag names.
fn bundled_locale(lower: &str) -> &'static str {
    if lower == "zhtw" || lower == "jp" {
        // The two bundled codes that are not a language tag.
        return if lower == "zhtw" { "zhtw" } else { "jp" };
    }
    if lower.starts_with("zh") {
        // The subtags that mean Traditional Chinese, the aliases Clash Verge
        // Rev's own i18n resolves to its Traditional catalog.
        let subtag = lower.split(['-', '_']).nth(1).unwrap_or("");
        let traditional = ["tw", "hk", "mo", "hant", "cht"]
            .iter()
            .any(|alias| subtag.starts_with(alias));
        return if traditional { "zhtw" } else { "zh" };
    }
    if lower.starts_with("ja") {
        return "jp";
    }
    let primary = lower.split(['-', '_']).next().unwrap_or("en");
    AVAILABLE_LOCALES
        .iter()
        .copied()
        .find(|&code| code == primary)
        .unwrap_or("en")
}

/// The languages the Settings offer besides [`FOLLOW_SYSTEM`], which comes
/// first: the languages Clash Verge Rev offers, in its order and under the
/// names each language gives itself. A code is the name of its locale
/// directory. "Follow system" has no name of its own here: it is written in
/// the language the application shows.
pub const LANGUAGES: [(&str, &str); 14] = [
    ("en", "English"),
    ("ru", "Русский"),
    ("zh", "简体中文"),
    ("fa", "فارسی"),
    ("tt", "Татарча"),
    ("id", "Bahasa Indonesia"),
    ("ar", "العربية"),
    ("ko", "한국어"),
    ("tr", "Türkçe"),
    ("de", "Deutsch"),
    ("es", "Español"),
    ("jp", "日本語"),
    ("zhtw", "繁體中文"),
    ("pt", "Português"),
];

/// [`LANGUAGES`] as a JSON array of `{"code", "name"}` objects, for the Settings.
#[must_use]
pub fn languages_json() -> String {
    let mut json = String::from("[");
    for (index, (code, name)) in LANGUAGES.iter().enumerate() {
        if index > 0 {
            json.push(',');
        }
        json.push_str(&format!("{{\"code\":\"{code}\",\"name\":\"{name}\"}}"));
    }
    json.push(']');
    json
}

#[cfg(test)]
mod tests {
    use super::{AVAILABLE_LOCALES, FOLLOW_SYSTEM, LANGUAGES, languages_json, locale_json, normalize_locale};

    #[test]
    fn every_bundled_locale_is_valid_json_with_its_own_strings() {
        for code in AVAILABLE_LOCALES {
            let parsed: serde_json::Value =
                serde_json::from_str(locale_json(code)).expect("bundled locale JSON parses");
            assert!(parsed.get("kde").is_some(), "{code} missing kde namespace");
            assert!(parsed.get("proxies").is_some(), "{code} missing proxies namespace");
        }
    }

    #[test]
    fn the_offered_languages_are_the_bundled_ones() {
        for (code, name) in LANGUAGES {
            assert!(AVAILABLE_LOCALES.contains(&code), "{code} is offered but not bundled");
            assert!(!name.trim().is_empty(), "{code} has no name");
        }
        for code in AVAILABLE_LOCALES {
            assert!(
                LANGUAGES.iter().any(|&(offered, _)| offered == *code),
                "{code} is bundled but not offered"
            );
        }
        let offered: serde_json::Value = serde_json::from_str(&languages_json()).expect("the list is JSON");
        assert_eq!(offered.as_array().map(Vec::len), Some(LANGUAGES.len()));
        assert_eq!(offered[0]["code"], "en");
        assert_eq!(offered[0]["name"], "English");
    }

    #[test]
    fn locale_tags_normalize() {
        // A bundled code names its own language, whatever is added to it.
        for code in AVAILABLE_LOCALES {
            assert_eq!(normalize_locale(code), *code);
            let upper = code.to_uppercase();
            let tagged = match *code {
                "jp" => "ja-JP".to_owned(),
                "zhtw" => "zh-TW".to_owned(),
                other => format!("{other}-{upper}"),
            };
            assert_eq!(normalize_locale(&tagged), *code, "{tagged}");
        }
        assert_eq!(normalize_locale("zh-CN"), "zh");
        assert_eq!(normalize_locale("zh"), "zh");
        assert_eq!(normalize_locale("zh-TW"), "zhtw");
        assert_eq!(normalize_locale("zh_TW"), "zhtw");
        assert_eq!(normalize_locale("zh-Hant"), "zhtw");
        assert_eq!(normalize_locale("zhtw"), "zhtw");
        assert_eq!(normalize_locale("en_US"), "en");
        assert_eq!(normalize_locale("ja-JP"), "jp");
        assert_eq!(normalize_locale("ja"), "jp");
        assert_eq!(normalize_locale("ar-EG"), "ar");
        assert_eq!(normalize_locale("pt-BR"), "pt");
        assert_eq!(normalize_locale(" FA_ir "), "fa");
        assert_eq!(normalize_locale("xx-UNKNOWN"), "en");
        assert_eq!(normalize_locale(""), "en");
    }

    #[test]
    fn following_the_system_loads_the_language_of_the_system() {
        // Whatever the system's locale is, the setting for it is one of the
        // bundles, the one that locale names when it is written out.
        let system = clash_core::platform_info::system_language();
        let expected = normalize_locale(&system);
        assert!(AVAILABLE_LOCALES.contains(&expected), "{system} resolves to {expected}");
        for written in [FOLLOW_SYSTEM, "AUTO", " auto "] {
            assert_eq!(normalize_locale(written), expected, "{written:?}");
        }
    }
}
