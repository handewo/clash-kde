// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The proxy backend, ported from Clash Verge Rev (`src-tauri/src`) without its
//! Tauri dependency.
//!
//! This crate must not depend on Qt: everything desktop-specific reaches it
//! through ports (traits in `ports`) that the application crate fills in. Its
//! tests run without a display.
//!
//! The code is Clash Verge Rev's as far as possible; each file says where it is
//! from and what differs. `pub` is the crate's intra-crate convention, as it is
//! upstream. What the application itself can reach is listed below; the other
//! modules are the backend's own.
// Upstream's setting: the backend's futures are deep.
#![recursion_limit = "512"]
#![allow(non_snake_case)]
#![allow(unreachable_pub)]
#![deny(clippy::expect_used, clippy::unwrap_used)]

/// What the UI can ask for, looked up by name.
pub mod api;
/// The order in which the backend comes up.
pub mod boot;
/// The shape of a failed command.
pub mod command_error;
pub mod config;
pub(crate) mod constants;
pub(crate) mod core;
pub(crate) mod enhance;
/// What the tray, the hotkeys and the session end ask of the backend.
pub mod feat;
/// What the backend knows about the machine and about itself.
pub mod platform_info;
/// The traits through which the backend touches the desktop.
pub mod ports;
/// The runtime the backend runs on.
pub mod runtime;
pub mod utils;

/// The application's canonical desktop identifier and display name.
pub use constants::{APP_ID, APP_NAME};
/// Global shortcuts: the desktop shortcut adapter dispatches triggers here.
pub use core::hotkey;
/// The tray: the application's tray port reports clicks and menu choices here.
pub use core::tray;

pub(crate) use clash_verge_logging::{Type, logging, logging_error};
