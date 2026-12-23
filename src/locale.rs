// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Aligns the process locale with the application's language setting.
//!
//! The UI has a language of its own, but three things follow the *process*
//! locale instead: the strings Qt and Kirigami translate themselves (standard
//! buttons, search fields), the formats Qt picks, and — through fontconfig —
//! the glyph variant Chinese text is drawn with. Fontconfig is asked for a
//! CJK font without a language, it orders the Noto CJK faces JP, KR, SC, TC;
//! in an English session with the UI set to 简体中文, every shared character
//! then comes out in its Japanese form (者 with a dot, 每 as 毎, …).
//!
//! So the locale environment is set to the UI language's locale before the
//! toolkit starts. A later language change therefore takes full effect after
//! a restart; the settings page says so.
//!
//! A right-to-left locale has a second effect, which is not wanted: Qt then
//! mirrors the whole application at start-up, and the layout is left-to-right
//! for every language, as Clash Verge Rev's is. `keepLeftToRight` in
//! `cpp/platform.cpp` keeps it so; it is called right after the application
//! exists.

/// Locale environment variables that decide the language, formats and font
/// choice. The `LC_*` variables for paper size, units, names and addresses are
/// left alone: they describe where the user is, not which language the UI is in.
const LANGUAGE_VARIABLES: [&str; 7] = [
    "LANG",
    "LC_ALL",
    "LC_CTYPE",
    "LC_MESSAGES",
    "LC_NUMERIC",
    "LC_TIME",
    "LC_COLLATE",
];

/// The locale each bundled UI language is written in. `language` is anything
/// [`i18n::normalize_locale`] accepts.
#[must_use]
pub fn posix_locale(language: &str) -> &'static str {
    match crate::i18n::normalize_locale(language) {
        "zh" => "zh_CN.UTF-8",
        "zhtw" => "zh_TW.UTF-8",
        "jp" => "ja_JP.UTF-8",
        "ko" => "ko_KR.UTF-8",
        "ar" => "ar_SA.UTF-8",
        "de" => "de_DE.UTF-8",
        "es" => "es_ES.UTF-8",
        "fa" => "fa_IR.UTF-8",
        "id" => "id_ID.UTF-8",
        "pt" => "pt_BR.UTF-8",
        "ru" => "ru_RU.UTF-8",
        "tr" => "tr_TR.UTF-8",
        "tt" => "tt_RU.UTF-8",
        _ => "en_US.UTF-8",
    }
}

/// Sets the locale environment to the locale of `language`. Returns whether
/// anything changed.
///
/// With [`crate::i18n::FOLLOW_SYSTEM`] the system's locale is the setting and
/// is left as it is. The variables are only lined up with the language the
/// application then shows when the environment names no language at all
/// (nothing set, `C`, `POSIX`): Clash Verge Rev's i18n falls back to one, and
/// its glyphs and the toolkit's strings should follow it just the same.
///
/// Only variables that are already set are overridden (besides `LANG`), so a
/// user's explicit category settings keep applying. Must run single-threaded
/// and before the toolkit starts: Qt and fontconfig read the locale once.
///
/// # Safety
///
/// The caller guarantees that no other thread is running.
pub unsafe fn sync(language: Option<&str>) -> bool {
    let Some(language) = language else {
        return false;
    };
    if !needs_change(language, environment_language().as_deref()) {
        return false;
    }
    let target = posix_locale(language);
    for name in LANGUAGE_VARIABLES {
        if name != "LANG" && std::env::var_os(name).is_none() {
            continue;
        }
        // SAFETY: guaranteed single-threaded by the caller.
        unsafe { std::env::set_var(name, target) };
    }
    true
}

/// The locale the environment names: the first of `LC_ALL`, `LC_MESSAGES`
/// and `LANG` that is set to something.
fn environment_language() -> Option<std::string::String> {
    ["LC_ALL", "LC_MESSAGES", "LANG"]
        .iter()
        .filter_map(std::env::var_os)
        .find(|value| !value.is_empty())
        .map(|value| value.to_string_lossy().into_owned())
}

/// Whether the environment has to be set to the locale of `language`, given
/// the locale the environment names now (`None` when it names none).
fn needs_change(language: &str, current: Option<&str>) -> bool {
    let follows_system = language.trim().eq_ignore_ascii_case(crate::i18n::FOLLOW_SYSTEM);
    match current.map(str::trim).filter(|current| !current.is_empty()) {
        // Following the system, its locale is the setting.
        Some(current) if follows_system && names_a_language(current) => false,
        Some(current) => !same_locale(current, posix_locale(language)),
        None => true,
    }
}

/// Whether a locale names a language. `C`, `POSIX` and `C.UTF-8` do not.
fn names_a_language(locale: &str) -> bool {
    let name = locale.trim().to_ascii_lowercase();
    !matches!(name.split(['.', '@']).next().unwrap_or(""), "" | "c" | "posix")
}

/// Whether two locale names differ only in case, coding and the `zh_TW` alias
/// used by the bundled locales.
fn same_locale(current: &str, target: &str) -> bool {
    let normal = |name: &str| {
        let lower = name.trim().to_ascii_lowercase();
        let (name, _) = lower.split_once('.').unwrap_or((&lower, ""));
        name.replace('_', "-")
    };
    let current = normal(current);
    let current = match current.as_str() {
        "zhtw" => "zh-tw".to_owned(),
        _ => current,
    };
    current == normal(target)
}

#[cfg(test)]
mod tests {
    use super::{names_a_language, needs_change, posix_locale, same_locale, sync};

    #[test]
    fn bundled_languages_map_to_their_locales() {
        assert_eq!(posix_locale("zh"), "zh_CN.UTF-8");
        assert_eq!(posix_locale("zh-CN"), "zh_CN.UTF-8");
        assert_eq!(posix_locale("zhtw"), "zh_TW.UTF-8");
        assert_eq!(posix_locale("zh-TW"), "zh_TW.UTF-8");
        // Every way of writing Traditional Chinese gives Traditional glyphs.
        assert_eq!(posix_locale("zh_TW"), "zh_TW.UTF-8");
        assert_eq!(posix_locale("zh-Hant-HK"), "zh_TW.UTF-8");
        assert_eq!(posix_locale("zh-HK"), "zh_TW.UTF-8");
        assert_eq!(posix_locale("zh-Hans"), "zh_CN.UTF-8");
        assert_eq!(posix_locale("jp"), "ja_JP.UTF-8");
        assert_eq!(posix_locale("ja-JP"), "ja_JP.UTF-8");
        assert_eq!(posix_locale("en"), "en_US.UTF-8");
        assert_eq!(posix_locale("de"), "de_DE.UTF-8");
        assert_eq!(posix_locale("fa-IR"), "fa_IR.UTF-8");
        assert_eq!(posix_locale("pt-BR"), "pt_BR.UTF-8");
        assert_eq!(posix_locale("tt"), "tt_RU.UTF-8");
        assert_eq!(posix_locale("klingon"), "en_US.UTF-8");
        assert_eq!(posix_locale(""), "en_US.UTF-8");
    }

    #[test]
    fn locale_names_are_compared_ignoring_case_coding_and_alias() {
        assert!(same_locale("zh_CN.UTF-8", "zh_CN.UTF-8"));
        assert!(same_locale("zh_CN.utf8", "zh_CN.UTF-8"));
        assert!(same_locale("zhtw", "zh_TW.UTF-8"));
        assert!(!same_locale("en_US.UTF-8", "zh_CN.UTF-8"));
        assert!(!same_locale("zh_TW.UTF-8", "zh_CN.UTF-8"));
    }

    #[test]
    fn locales_that_name_no_language_are_told_from_the_others() {
        assert!(!names_a_language("C"));
        assert!(!names_a_language("posix"));
        assert!(!names_a_language("C.UTF-8"));
        assert!(!names_a_language(""));
        assert!(names_a_language("en_US.UTF-8"));
        assert!(names_a_language("zh_CN.UTF-8"));
        assert!(names_a_language("de_DE@euro"));
    }

    #[test]
    fn following_the_system_leaves_the_systems_locale_alone() {
        // Whatever it is, even where its writing differs from the application's.
        assert!(!needs_change("auto", Some("zh_TW.UTF-8")));
        assert!(!needs_change("AUTO", Some("ja_JP.utf8")));
        assert!(!needs_change("auto", Some("de_DE@euro")));
        // With no language in the environment the application's language is used,
        // as it is for a language of its own.
        assert!(needs_change("auto", None));
        assert!(needs_change("auto", Some("")));
        assert!(needs_change("auto", Some("C")));
        assert!(needs_change("auto", Some("POSIX")));
    }

    #[test]
    fn a_language_of_the_application_replaces_the_systems_locale() {
        // The system's language may be written another way than the setting.
        assert!(needs_change("zh", Some("zh_TW.UTF-8")));
        assert!(needs_change("en", Some("de_DE.UTF-8")));
        assert!(!needs_change("zh-TW", Some("zh_TW.UTF-8")));
    }

    #[test]
    fn a_missing_language_leaves_the_environment_alone() {
        // Returns before touching the environment, so the other tests of this
        // binary may read it at the same time.
        assert!(!unsafe { sync(None) });
    }
}
