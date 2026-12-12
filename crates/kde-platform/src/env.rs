// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Process environment fixes that have to happen before any other thread starts.

use std::ffi::OsStr;

/// Sets the variables a Plasma session would have set.
///
/// The system proxy support lives in a crate that takes the KDE code path only
/// when `XDG_CURRENT_DESKTOP` is exactly `KDE` and `KDE_SESSION_VERSION` is
/// `6`. Launched from a bare terminal or a systemd user unit, neither is set,
/// and it would silently write GNOME's settings instead of `kioslaverc`.
/// This application is KDE-only, so both are defaulted here.
///
/// Must be the first thing the process does: `std::env::set_var` is unsafe once
/// other threads exist.
pub fn normalise_desktop_environment() {
    // SAFETY: the caller guarantees that no other thread exists yet.
    unsafe {
        set_default("XDG_CURRENT_DESKTOP", "KDE");
        set_default("KDE_SESSION_VERSION", "6");
    }
}

/// Sets `name` to `value` unless it is already set.
///
/// # Safety
///
/// Only call while the process is single-threaded.
unsafe fn set_default<K: AsRef<OsStr>>(name: K, value: &str) {
    if std::env::var_os(&name).is_none() {
        // SAFETY: as above; the caller guarantees a single-threaded process.
        unsafe { std::env::set_var(name, value) };
    }
}
