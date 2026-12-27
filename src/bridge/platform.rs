// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Declarations for `cpp/platform.cpp`, the only hand-written C++ in the
//! project.
//!
//! CXX exposes these as safe functions, but they are only valid on the Qt GUI
//! thread. Code outside that thread goes through `main_thread::queue`.

#[cxx::bridge(namespace = "clash_kde")]
pub mod ffi {
    unsafe extern "C++" {
        include!("clash-kde/platform.h");

        fn setQuitOnLastWindowClosed(value: bool);
        fn exitApp(code: i32);
        fn mainWindowState() -> i32;
        fn showMainWindow(activate: bool);
        fn hideMainWindow();
        fn ensureIconTheme();
        fn setApplicationIcon(png: &[u8]);
        fn grabMainWindow(path: String) -> bool;
        fn setApplicationIdentity(app_name: &str, org_name: &str, org_domain: &str);
        fn setClipboardText(text: &str);
        fn setColorScheme(mode: &str, light: &str, dark: &str);
        fn ownIconAsPng(resource: &str, size: i32) -> Vec<u8>;
        /// Sets the direction of the layout: right to left for the languages
        /// that read that way (`rightToLeft`), left to right for the others.
        fn setLayoutDirection(rightToLeft: bool);
        fn installQtTranslations();
    }
}

/// The two colour schemes the theme setting chooses between, KDE's Breeze
/// Light and Breeze Dark (`assets/color-schemes/`, from Plasma's Breeze).
const BREEZE_LIGHT: &str = include_str!("../../assets/color-schemes/BreezeLight.colors");
const BREEZE_DARK: &str = include_str!("../../assets/color-schemes/BreezeDark.colors");

/// Makes the whole application use Breeze Light (`"light"`) or Breeze Dark
/// (`"dark"`), or the session's colours again (anything else, `"system"`).
/// Qt GUI thread only.
pub fn set_color_scheme(mode: &str) {
    ffi::setColorScheme(mode, BREEZE_LIGHT, BREEZE_DARK);
}
