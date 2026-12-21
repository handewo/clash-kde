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
        fn setColorScheme(mode: &str);
        fn keepLeftToRight();
        fn installQtTranslations();
    }
}
