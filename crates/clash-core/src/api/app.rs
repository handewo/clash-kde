// Ported from Clash Verge Rev, `src-tauri/src/cmd/app.rs` (GPL-3.0-only), and
// the commands of its sysinfo plugin.

use super::CmdResult;
use crate::command_error::StringifyErr as _;
use crate::platform_info;
use crate::{feat, utils::dirs};

pub fn open_app_dir() -> CmdResult<()> {
    let app_dir = dirs::app_home_dir().stringify_err()?;
    crate::utils::help::open_file(app_dir).stringify_err()
}

pub fn open_core_dir() -> CmdResult<()> {
    crate::utils::help::open_core_dir().stringify_err()
}

pub fn open_logs_dir() -> CmdResult<()> {
    crate::utils::help::open_logs_dir().stringify_err()
}

pub async fn exit_app() {
    feat::quit().await;
}

pub async fn restart_app() -> CmdResult<()> {
    feat::restart_app().await;
    Ok(())
}

pub fn get_app_dir() -> CmdResult<std::string::String> {
    let app_home_dir = dirs::app_home_dir().stringify_err()?.to_string_lossy().into();
    Ok(app_home_dir)
}

pub async fn download_icon_cache(
    url: std::string::String,
    name: std::string::String,
) -> CmdResult<std::string::String> {
    let url: tristr::alias::String = url.into();
    let name: tristr::alias::String = name.into();
    feat::download_icon_cache(url, name).await.map(Into::into)
}

pub async fn copy_icon_file(path: std::string::String, icon_info: feat::IconInfo) -> CmdResult<std::string::String> {
    let path: tristr::alias::String = path.into();
    feat::copy_icon_file(path, icon_info).await.map(Into::into)
}

#[derive(serde::Serialize)]
pub struct SystemInfo {
    pub system_name: std::string::String,
    pub system_version: std::string::String,
}

pub fn get_system_info() -> Result<SystemInfo, std::string::String> {
    let platform = platform_info::platform();
    Ok(SystemInfo {
        system_name: platform.sysinfo.system_name,
        system_version: platform.sysinfo.system_version,
    })
}

/// 获取应用的运行时间（毫秒）
pub fn get_app_uptime() -> Result<u128, std::string::String> {
    Ok(platform_info::app_startup_time().elapsed().as_millis())
}

pub fn export_diagnostic_info() -> Result<(), std::string::String> {
    let info = platform_info::platform().to_string();
    crate::ports::clipboard()
        .set_text(info)
        .map_err(|error| error.to_string())
}
