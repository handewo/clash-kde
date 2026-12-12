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
