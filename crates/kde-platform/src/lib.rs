// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Linux and KDE Plasma adapters.
//!
//! Nothing here depends on Qt or on the backend: each module is a small piece
//! of desktop integration that the application crate wires into the backend's
//! ports.

pub mod autostart;
pub mod env;
pub mod hotkeys;
pub mod icons;
pub mod notifier;
pub mod tray;

/// How the application identifies itself to the desktop session.
///
/// Passed in by the application crate so that `kde-platform` carries no
/// application-specific constants of its own.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AppIdentity {
    /// Reverse-DNS identifier (`.desktop` basename, `desktop-entry`
    /// notification hint, prefix of the tray's StatusNotifierItem id).
    pub app_id: String,
    /// Human-readable application name (tray title/menu, notification
    /// `app_name`, desktop entry `Name`).
    pub display_name: String,
    /// Theme icon name (`.desktop` `Icon`, notification `app_icon`).
    pub icon_name: String,
}

impl AppIdentity {
    /// Builds an identity from its identifier, display name and icon name.
    #[must_use]
    pub fn new(app_id: impl Into<String>, display_name: impl Into<String>, icon_name: impl Into<String>) -> Self {
        Self {
            app_id: app_id.into(),
            display_name: display_name.into(),
            icon_name: icon_name.into(),
        }
    }
}
