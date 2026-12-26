// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! What the backend knows about the machine and about itself.
//!
//! Takes the place of Clash Verge Rev's `tauri-plugin-clash-verge-sysinfo`,
//! which kept the same facts in Tauri's managed state.

use parking_lot::RwLock;
use std::{
    fmt::{Debug, Display},
    sync::LazyLock,
    time::Instant,
};
use sysinfo::{Networks, System};

#[derive(Clone)]
pub struct SysInfo {
    pub system_name: String,
    pub system_version: String,
    pub system_kernel_version: String,
    pub system_arch: String,
}

impl Default for SysInfo {
    #[inline]
    fn default() -> Self {
        let system_name = System::name().unwrap_or_else(|_| "Null".into());
        let system_version = System::long_os_version().unwrap_or_else(|_| "Null".into());
        let system_kernel_version = System::kernel_version().unwrap_or_else(|_| "Null".into());
        let system_arch = System::cpu_arch();
        Self {
            system_name,
            system_version,
            system_kernel_version,
            system_arch,
        }
    }
}

#[derive(Clone)]
pub struct AppInfo {
    app_version: String,
    app_core_mode: String,
    pub app_startup_time: Instant,
    pub app_is_admin: bool,
}

impl Default for AppInfo {
    #[inline]
    fn default() -> Self {
        let app_version = "0.0.0".into();
        let app_core_mode = "NotRunning".into();
        let app_is_admin = false;
        let app_startup_time = Instant::now();
        Self {
            app_version,
            app_core_mode,
            app_startup_time,
            app_is_admin,
        }
    }
}

#[derive(Default, Clone)]
pub struct Platform {
    pub sysinfo: SysInfo,
    pub appinfo: AppInfo,
}

impl Debug for Platform {
    #[inline]
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Platform")
            .field("system_name", &self.sysinfo.system_name)
            .field("system_version", &self.sysinfo.system_version)
            .field("system_kernel_version", &self.sysinfo.system_kernel_version)
            .field("system_arch", &self.sysinfo.system_arch)
            .field("app_version", &self.appinfo.app_version)
            .field("app_core_mode", &self.appinfo.app_core_mode)
            .field("app_is_admin", &self.appinfo.app_is_admin)
            .finish()
    }
}

impl Display for Platform {
    #[inline]
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(
            f,
            "System Name: {}\nSystem Version: {}\nSystem kernel Version: {}\nSystem Arch: {}\nApp Version: {}\nRunning Mode: {}\nIs Admin: {}",
            self.sysinfo.system_name,
            self.sysinfo.system_version,
            self.sysinfo.system_kernel_version,
            self.sysinfo.system_arch,
            self.appinfo.app_version,
            self.appinfo.app_core_mode,
            self.appinfo.app_is_admin
        )
    }
}

static PLATFORM: LazyLock<RwLock<Platform>> = LazyLock::new(|| RwLock::new(Platform::default()));

#[inline]
fn is_binary_admin() -> bool {
    // SAFETY: `geteuid` has no preconditions.
    unsafe { libc::geteuid() == 0 }
}

/// Records the application's version and that it is running with elevated
/// rights, if it is. Called once, at boot.
pub fn init(app_version: impl Into<String>) {
    let mut platform = PLATFORM.write();
    platform.appinfo.app_version = app_version.into();
    platform.appinfo.app_is_admin = is_binary_admin();
}

/// The application's version, as recorded at boot.
#[inline]
pub fn app_version() -> std::string::String {
    PLATFORM.read().appinfo.app_version.clone()
}

/// A copy of everything known, for diagnostics.
pub fn platform() -> Platform {
    PLATFORM.read().clone()
}

#[inline]
pub fn current_gid() -> u32 {
    // SAFETY: `getgid` has no preconditions.
    unsafe { libc::getgid() }
}

#[inline]
pub fn list_network_interfaces() -> Vec<String> {
    let Ok(mut networks) = Networks::new() else {
        return Vec::new();
    };
    networks.refresh(false);
    networks
        .keys()
        .map(|name| name.to_string_lossy().into_owned())
        .collect()
}

/// Records how the core is running, for the "about" view and diagnostics.
#[inline]
pub fn set_app_core_mode(mode: impl Into<String>) {
    PLATFORM.write().appinfo.app_core_mode = mode.into();
}

/// When the application started.
#[inline]
pub fn app_startup_time() -> Instant {
    PLATFORM.read().appinfo.app_startup_time
}

/// Whether the application runs with elevated rights.
#[inline]
pub fn is_admin() -> bool {
    PLATFORM.read().appinfo.app_is_admin
}

/// The release page of the privileged service the application ships. The
/// service is Clash Verge Rev's `clash-verge-service`: `scripts/fetch-runtime.sh`
/// takes it from the release that is named after the version of the client
/// library the backend is built against, and checks it against the release's
/// `SHA256SUMS`. The Settings say so where the service is installed from.
#[must_use]
pub fn service_release_url() -> String {
    format!(
        "https://github.com/clash-verge-rev/clash-verge-service-ipc/releases/tag/v{}",
        clash_verge_service_ipc::VERSION
    )
}

/// The releases of the core on GitHub. An upgrade takes a Release core from
/// its latest release there and an Alpha core from its pre-release
/// (`feat::core_upgrade`, which downloads under this address). The Settings
/// say so where a new core comes from.
#[must_use]
pub const fn core_release_url() -> &'static str {
    "https://github.com/MetaCubeX/mihomo/releases"
}

/// The release on GitHub from where the core downloads its GeoData: GeoIP,
/// GeoSite, the MMDB and the ASN database. These are mihomo's own addresses
/// (`config.go` of v1.19.34); the configuration this application gives the
/// core does not replace them.
#[must_use]
pub const fn geodata_url() -> &'static str {
    "https://github.com/MetaCubeX/meta-rules-dat/releases/latest"
}

/// The language of the system, as Clash Verge Rev's i18n finds it: the code
/// of a locale (`en_US`, `zh-CN`), or `zh` where the environment names none.
/// The application's language setting offers it as "follow system".
#[must_use]
pub fn system_language() -> std::string::String {
    clash_verge_i18n::system_language().into_owned()
}

#[cfg(test)]
mod tests {
    use super::{core_release_url, geodata_url, service_release_url, system_language};

    #[test]
    fn the_sources_the_settings_name_are_addresses_on_github() {
        for url in [core_release_url(), geodata_url()] {
            assert!(url.starts_with("https://github.com/MetaCubeX/"), "{url}");
            assert!(url.contains("/releases"), "{url}");
            assert!(!url.ends_with('/'), "{url}");
            assert!(!url.contains(char::is_whitespace), "{url}");
        }
    }

    #[test]
    fn the_service_release_page_is_named_after_the_client_library() {
        let url = service_release_url();
        assert!(url.starts_with("https://github.com/clash-verge-rev/clash-verge-service-ipc/releases/tag/v"));
        assert!(url.ends_with(clash_verge_service_ipc::VERSION));
        assert!(!url.contains(char::is_whitespace));
    }

    #[test]
    fn the_system_language_is_something_a_setting_can_hold() {
        let language = system_language();
        assert!(!language.trim().is_empty());
        assert!(!language.contains(char::is_whitespace));
    }

    #[test]
    fn the_service_the_build_fetches_is_that_release() {
        // What the page names has to be what the fetch script downloads by
        // default, or the Settings would send the user to the wrong release.
        let script = include_str!("../../../scripts/fetch-runtime.sh");
        let Some((_, rest)) = script.split_once("SERVICE_VERSION=\"${SERVICE_VERSION:-") else {
            unreachable!("scripts/fetch-runtime.sh no longer sets SERVICE_VERSION as it did");
        };
        let version = rest.split(['}', '"']).next().unwrap_or("");
        assert_eq!(version, clash_verge_service_ipc::VERSION);
    }
}
