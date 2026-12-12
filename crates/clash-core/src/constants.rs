// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Ported from Clash Verge Rev (`src-tauri/src/constants.rs`), without the
//! constants of the platforms this application does not run on.

use std::time::Duration;

/// The application's reverse-DNS identifier (desktop entry, icon, notifications,
/// autostart, tray). Never changes across build modes; see `utils::dirs::APP_ID`
/// for the data-directory name, which carries a `.dev` suffix in debug builds.
pub const APP_ID: &str = "io.github.handewo.clash-kde";

/// The application's name as a person reads it.
pub const APP_NAME: &str = "Clash KDE";

pub mod network {
    pub const DEFAULT_EXTERNAL_CONTROLLER: &str = "127.0.0.1:9097";

    pub mod ports {
        pub const DEFAULT_REDIR: u16 = 7895;
        pub const DEFAULT_TPROXY: u16 = 7896;
        pub const DEFAULT_MIXED: u16 = 7897;
        pub const DEFAULT_SOCKS: u16 = 7898;
        pub const DEFAULT_HTTP: u16 = 7899;
    }
}

pub mod timing {
    use super::Duration;

    pub const CONFIG_UPDATE_DEBOUNCE: Duration = Duration::from_millis(300);
    pub const STARTUP_ERROR_DELAY: Duration = Duration::from_secs(2);

    // How long a re-asked staging request is worth waiting for. One that already landed answers in
    // milliseconds; anything slower means the Service is still working, so ReplaceCore beats waiting.
    pub const STAGE_CONFIRM_TIMEOUT: Duration = Duration::from_secs(5);

    pub const RUNTIME_PROVIDER_SYNC_DELAY: Duration = Duration::from_secs(15);
    pub const RUNTIME_PROVIDER_SYNC_RETRY_DELAY: Duration = Duration::from_secs(15);
    // mihomo rewrites provider caches in place.
    pub const RUNTIME_PROVIDER_SETTLE: Duration = Duration::from_secs(2);
}

pub mod profile {
    /// Floor, in minutes, for how often a profile may auto-update (24 hours).
    pub const MIN_UPDATE_INTERVAL: u64 = 1440;
}

pub mod files {
    pub const RUNTIME_CONFIG: &str = "clash-verge.yaml";
    pub const CHECK_CONFIG: &str = "clash-verge-check.yaml";
    pub const DNS_CONFIG: &str = "dns_config.yaml";
}

pub mod tun {
    pub const DEFAULT_STACK: &str = "mips";

    pub const DNS_HIJACK: &[&str] = &["any:53"];
}
