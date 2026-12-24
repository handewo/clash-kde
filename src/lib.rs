// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! `clash-kde` — the application crate: the Qt event loop, the QML module and
//! the bridge to the backend.
//!
//! The library target exists so that tests and examples can initialise the QML
//! module; `main` is a one-line wrapper around [`run`].

pub mod adapters;
pub mod app;
pub mod bridge;
pub mod cli;
pub mod dbus_api;
pub mod i18n;
pub mod locale;
pub mod main_thread;
pub mod smoke;
pub mod tun;

/// Reverse-DNS identifier and display name of the application, owned by the
/// backend so the desktop adapters never carry a second copy.
pub use clash_core::{APP_ID, APP_NAME};

/// The QML module URI as a resource path.
const QML_MODULE_PATH: &str = "qrc:/qt/qml/io/github/handewo/clash_kde";

pub use app::run;

/// The identity passed into `kde-platform` adapters.
#[must_use]
pub fn identity() -> kde_platform::AppIdentity {
    kde_platform::AppIdentity::new(APP_ID, APP_NAME, APP_ID)
}
