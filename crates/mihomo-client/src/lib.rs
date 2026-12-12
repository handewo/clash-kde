// SPDX-FileCopyrightText: 2025 oomeow
// SPDX-FileContributor: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! A client for mihomo's REST and websocket API, over TCP or a unix socket.
//!
//! Extracted from [tauri-plugin-mihomo] at revision `7e4fa86` (GPL-3.0-only,
//! Copyright (c) oomeow). The Tauri plugin and its TypeScript bindings are
//! gone; what a desktop shell needs is kept. The module documentation says
//! what changed in each file.
//!
//! [tauri-plugin-mihomo]: https://github.com/clash-verge-rev/tauri-plugin-mihomo

mod client;
mod error;
pub mod mock;
pub mod models;
mod stream;

pub use client::{ConnectionManager, Mihomo, MihomoContext, StreamEvent, StreamSpec, Subscription};
pub use error::{Error, Result};
pub use models::Protocol;

use std::sync::OnceLock;
use std::time::Duration;

/// Timeout of an ordinary request.
pub const DEFAULT_REQUEST_TIMEOUT: Duration = Duration::from_secs(5);
/// Must outlast mihomo's 20s provider fetch, or its error response is lost to
/// a client timeout.
pub const PROVIDER_UPDATE_TIMEOUT: Duration = Duration::from_secs(30);

static GLOBAL: OnceLock<Mihomo> = OnceLock::new();

/// Makes `mihomo` the client the whole backend shares. `Err` carries it back if
/// one is already installed.
pub fn install_global(mihomo: Mihomo) -> std::result::Result<(), Mihomo> {
    GLOBAL.set(mihomo)
}

/// The shared client; `None` until [`install_global`] was called.
pub fn global() -> Option<&'static Mihomo> {
    GLOBAL.get()
}
