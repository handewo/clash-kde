// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Global keyboard shortcuts wired through the `hotkeys` port
//! (`org.kde.kglobalaccel` on Plasma 6).

use crate::config::Config;
use crate::core::notify::NoticeStatus;
use crate::core::{CoreManager, handle};
use crate::feat;
use crate::ports::{HotkeyBinding, hotkeys};
use crate::runtime::AsyncHandler;
use crate::singleton;
use crate::utils::notification::{NotificationEvent, notify_event};
use anyhow::{Result, bail};
use clash_verge_logging::{Type, logging};
use std::fmt;
use std::str::FromStr;

/// Global shortcut actions supported on Linux/KDE.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum HotkeyFunction {
    OpenOrCloseDashboard,
    ClashModeRule,
    ClashModeGlobal,
    ClashModeDirect,
    ToggleSystemProxy,
    ToggleTunMode,
    ReactivateProfiles,
    Quit,
}

impl HotkeyFunction {
    #[must_use]
    pub const fn label(self) -> &'static str {
        match self {
            Self::OpenOrCloseDashboard => "Show or hide Clash KDE",
            Self::ClashModeRule => "Switch to Rule mode",
            Self::ClashModeGlobal => "Switch to Global mode",
            Self::ClashModeDirect => "Switch to Direct mode",
            Self::ToggleSystemProxy => "Toggle System Proxy",
            Self::ToggleTunMode => "Toggle TUN Mode",
            Self::ReactivateProfiles => "Reactivate Profiles",
            Self::Quit => "Quit Clash KDE",
        }
    }
}

impl fmt::Display for HotkeyFunction {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        let s = match self {
            Self::OpenOrCloseDashboard => "open_or_close_dashboard",
            Self::ClashModeRule => "clash_mode_rule",
            Self::ClashModeGlobal => "clash_mode_global",
            Self::ClashModeDirect => "clash_mode_direct",
            Self::ToggleSystemProxy => "toggle_system_proxy",
            Self::ToggleTunMode => "toggle_tun_mode",
            Self::ReactivateProfiles => "reactivate_profiles",
            Self::Quit => "quit",
        };
        write!(f, "{s}")
    }
}

impl FromStr for HotkeyFunction {
    type Err = anyhow::Error;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        match s.trim() {
            "open_or_close_dashboard" => Ok(Self::OpenOrCloseDashboard),
            "clash_mode_rule" => Ok(Self::ClashModeRule),
            "clash_mode_global" => Ok(Self::ClashModeGlobal),
            "clash_mode_direct" => Ok(Self::ClashModeDirect),
            "toggle_system_proxy" => Ok(Self::ToggleSystemProxy),
            "toggle_tun_mode" => Ok(Self::ToggleTunMode),
            "reactivate_profiles" => Ok(Self::ReactivateProfiles),
            "quit" => Ok(Self::Quit),
            other => bail!("invalid hotkey function: {other}"),
        }
    }
}

#[derive(Default)]
pub struct Hotkey;

singleton!(Hotkey, HOTKEY);

impl Hotkey {
    const fn new() -> Self {
        Self
    }

    /// Reads the saved hotkey configuration and synchronizes it with the
    /// desktop shortcut daemon.
    pub async fn init(&self) -> Result<()> {
        let verge = Config::verge().await.latest_arc();
        let enabled = verge.enable_global_hotkey.unwrap_or(true);
        let raw = verge.hotkeys.clone().unwrap_or_default();
        self.apply(enabled, &raw).await
    }

    /// Re-registers shortcuts after a settings update.
    pub async fn sync_from_config(&self) -> Result<()> {
        let verge = Config::verge().await.latest_arc();
        let enabled = verge.enable_global_hotkey.unwrap_or(true);
        let raw = verge.hotkeys.clone().unwrap_or_default();
        self.apply(enabled, &raw).await
    }

    async fn apply(&self, enabled: bool, entries: &[tristr::alias::String]) -> Result<()> {
        let bindings = if enabled { parse_bindings(entries) } else { Vec::new() };
        hotkeys().sync(bindings).await
    }

    /// Dispatches a triggered shortcut action id from the desktop daemon.
    pub fn trigger(&self, action_id: &str) {
        let Ok(function) = HotkeyFunction::from_str(action_id) else {
            logging!(warn, Type::Hotkey, "unknown global shortcut action: {action_id}");
            return;
        };
        logging!(info, Type::Hotkey, "global shortcut triggered: {function}");
        match function {
            HotkeyFunction::OpenOrCloseDashboard => {
                AsyncHandler::spawn(|| async {
                    feat::open_or_close_dashboard().await;
                    notify_event(NotificationEvent::DashboardToggled).await;
                });
            }
            HotkeyFunction::ClashModeRule => {
                AsyncHandler::spawn(|| async {
                    let _ = feat::change_clash_mode("rule".into()).await;
                    notify_event(NotificationEvent::ClashModeChanged { mode: "Rule" }).await;
                });
            }
            HotkeyFunction::ClashModeGlobal => {
                AsyncHandler::spawn(|| async {
                    let _ = feat::change_clash_mode("global".into()).await;
                    notify_event(NotificationEvent::ClashModeChanged { mode: "Global" }).await;
                });
            }
            HotkeyFunction::ClashModeDirect => {
                AsyncHandler::spawn(|| async {
                    let _ = feat::change_clash_mode("direct".into()).await;
                    notify_event(NotificationEvent::ClashModeChanged { mode: "Direct" }).await;
                });
            }
            HotkeyFunction::ToggleSystemProxy => {
                AsyncHandler::spawn(|| async {
                    let _ = feat::toggle_system_proxy().await;
                });
            }
            HotkeyFunction::ToggleTunMode => {
                AsyncHandler::spawn(|| async {
                    feat::toggle_tun_mode(None).await;
                });
            }
            HotkeyFunction::ReactivateProfiles => {
                AsyncHandler::spawn(|| async {
                    match CoreManager::global().update_config_forced().await {
                        Ok(outcome) if outcome.is_valid() => {
                            handle::Handle::refresh_clash();
                        }
                        Ok(outcome) => {
                            handle::Handle::notice(NoticeStatus::ReactivateProfilesError, outcome.to_string());
                        }
                        Err(err) => {
                            handle::Handle::notice(NoticeStatus::ReactivateProfilesError, format!("{err:#}"));
                        }
                    }
                });
            }
            HotkeyFunction::Quit => {
                AsyncHandler::spawn(|| async {
                    feat::quit().await;
                });
            }
        }
    }
}

/// Parses Clash Verge Rev's `"{func},{key}"` hotkey entries into typed bindings.
#[must_use]
pub fn parse_bindings(entries: &[tristr::alias::String]) -> Vec<HotkeyBinding> {
    let mut out = Vec::new();
    for raw in entries {
        let Some((func_str, key_str)) = raw.as_str().split_once(',') else {
            continue;
        };
        let key = key_str.trim();
        if key.is_empty() {
            continue;
        }
        if let Ok(func) = HotkeyFunction::from_str(func_str) {
            out.push(HotkeyBinding {
                action_id: func.to_string(),
                label: func.label().to_owned(),
                shortcut: key.to_owned(),
            });
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::{HotkeyFunction, parse_bindings};
    use std::str::FromStr as _;

    #[test]
    fn parses_valid_verge_hotkey_entries() {
        let input = vec![
            "open_or_close_dashboard,Ctrl+Shift+C".into(),
            "toggle_system_proxy,Alt+P".into(),
            "toggle_tun_mode,".into(),
            "unknown_action,Ctrl+X".into(),
        ];
        let parsed = parse_bindings(&input);
        assert_eq!(parsed.len(), 2);
        assert_eq!(parsed[0].action_id, "open_or_close_dashboard");
        assert_eq!(parsed[0].shortcut, "Ctrl+Shift+C");
        assert_eq!(parsed[1].action_id, "toggle_system_proxy");
        assert_eq!(parsed[1].shortcut, "Alt+P");
    }

    #[test]
    fn hotkey_function_roundtrips_display_and_from_str() {
        let all = [
            HotkeyFunction::OpenOrCloseDashboard,
            HotkeyFunction::ClashModeRule,
            HotkeyFunction::ClashModeGlobal,
            HotkeyFunction::ClashModeDirect,
            HotkeyFunction::ToggleSystemProxy,
            HotkeyFunction::ToggleTunMode,
            HotkeyFunction::ReactivateProfiles,
            HotkeyFunction::Quit,
        ];
        for func in all {
            assert_eq!(HotkeyFunction::from_str(&func.to_string()).ok(), Some(func));
        }
    }
}
