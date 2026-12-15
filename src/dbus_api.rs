// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Session D-Bus control interface (`io.github.handewo.clash_kde`, object
//! `/io/github/handewo/clash_kde/Control`, interface `io.github.handewo.clash_kde.Control`)
//! consumed by `clash-kde-ctl` and the Plasma 6 panel plasmoid.
//!
//! Also runs the lightweight telemetry loop that streams live traffic/memory
//! rates to D-Bus properties and updates tray speed text when
//! `enable_tray_speed` is enabled.

use crate::adapters;
use clash_core::api;
use clash_core::ports::{self, WindowState};
use clash_core::runtime::AsyncHandler;
use mihomo_client::{StreamEvent, StreamSpec};
use serde_json::{Value, json};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, OnceLock};
use std::time::Duration;
use zbus::interface;

pub const BUS_NAME: &str = "io.github.handewo.clash_kde";
pub const OBJECT_PATH: &str = "/io/github/handewo/clash_kde/Control";

static HANDLE: OnceLock<DbusServiceHandle> = OnceLock::new();

struct TelemetryState {
    up_rate: AtomicU64,
    down_rate: AtomicU64,
    memory: AtomicU64,
    stopped: AtomicBool,
}

impl TelemetryState {
    const fn new() -> Self {
        Self {
            up_rate: AtomicU64::new(0),
            down_rate: AtomicU64::new(0),
            memory: AtomicU64::new(0),
            stopped: AtomicBool::new(false),
        }
    }
}

struct DbusServiceHandle {
    telemetry: Arc<TelemetryState>,
}

struct ControlInterface {
    telemetry: Arc<TelemetryState>,
}

fn dbus_err(err: impl std::fmt::Display) -> zbus::fdo::Error {
    zbus::fdo::Error::Failed(err.to_string())
}

async fn call_api(name: &str, args: Value) -> Result<Value, zbus::fdo::Error> {
    api::dispatch(name, args)
        .await
        .map_err(|failure| dbus_err(failure.detail))
}

#[interface(name = "io.github.handewo.clash_kde.Control")]
impl ControlInterface {
    #[zbus(property)]
    async fn mode(&self) -> String {
        call_api("get_clash_mode", json!({}))
            .await
            .ok()
            .and_then(|v| v.as_str().map(ToOwned::to_owned))
            .unwrap_or_else(|| "rule".to_owned())
    }

    #[zbus(property)]
    async fn running_mode(&self) -> String {
        call_api("get_runtime_state", json!({}))
            .await
            .ok()
            .and_then(|v| v.get("mode").and_then(Value::as_str).map(ToOwned::to_owned))
            .unwrap_or_else(|| "NotRunning".to_owned())
    }

    #[zbus(property)]
    async fn system_proxy(&self) -> bool {
        call_api("get_verge_config", json!({}))
            .await
            .ok()
            .and_then(|v| v.get("enable_system_proxy").and_then(Value::as_bool))
            .unwrap_or(false)
    }

    #[zbus(property)]
    async fn tun_enabled(&self) -> bool {
        call_api("get_verge_config", json!({}))
            .await
            .ok()
            .and_then(|v| v.get("enable_tun_mode").and_then(Value::as_bool))
            .unwrap_or(false)
    }

    #[zbus(property)]
    async fn active_profile(&self) -> String {
        let Ok(profiles) = call_api("get_profiles", json!({})).await else {
            return String::new();
        };
        let Some(current) = profiles.get("current").and_then(Value::as_str) else {
            return String::new();
        };
        profiles
            .get("items")
            .and_then(Value::as_array)
            .and_then(|items| {
                items
                    .iter()
                    .find(|item| item.get("uid").and_then(Value::as_str) == Some(current))
                    .and_then(|item| item.get("name").and_then(Value::as_str))
            })
            .unwrap_or(current)
            .to_owned()
    }

    #[zbus(property)]
    fn up_rate(&self) -> u64 {
        self.telemetry.up_rate.load(Ordering::Relaxed)
    }

    #[zbus(property)]
    fn down_rate(&self) -> u64 {
        self.telemetry.down_rate.load(Ordering::Relaxed)
    }

    #[zbus(property)]
    fn memory(&self) -> u64 {
        self.telemetry.memory.load(Ordering::Relaxed)
    }

    async fn get_status(&self) -> zbus::fdo::Result<String> {
        let mode = self.mode().await;
        let running_mode = self.running_mode().await;
        let system_proxy = self.system_proxy().await;
        let tun_enabled = self.tun_enabled().await;
        let active_profile = self.active_profile().await;
        let clash_info = call_api("get_clash_info", json!({})).await.ok();
        let mixed_port = clash_info
            .as_ref()
            .and_then(|v| v.get("mixed_port").and_then(Value::as_u64))
            .unwrap_or(0);
        let core_version = call_api("mihomo_get_version", json!({}))
            .await
            .ok()
            .and_then(|v| v.get("version").and_then(Value::as_str).map(ToOwned::to_owned))
            .unwrap_or_default();

        Ok(json!({
            "mode": mode,
            "runningMode": running_mode,
            "systemProxy": system_proxy,
            "tunEnabled": tun_enabled,
            "activeProfile": active_profile,
            "upRate": self.telemetry.up_rate.load(Ordering::Relaxed),
            "downRate": self.telemetry.down_rate.load(Ordering::Relaxed),
            "memory": self.telemetry.memory.load(Ordering::Relaxed),
            "mixedPort": mixed_port,
            "coreVersion": core_version,
            "appVersion": env!("CARGO_PKG_VERSION"),
        })
        .to_string())
    }

    async fn set_mode(&self, mode: &str) -> zbus::fdo::Result<()> {
        call_api("patch_clash_mode", json!({ "payload": mode.to_lowercase() })).await?;
        Ok(())
    }

    async fn set_system_proxy(&self, enabled: bool) -> zbus::fdo::Result<()> {
        call_api(
            "patch_verge_config",
            json!({ "payload": { "enable_system_proxy": enabled } }),
        )
        .await?;
        Ok(())
    }

    async fn toggle_system_proxy(&self) -> zbus::fdo::Result<bool> {
        let next = !self.system_proxy().await;
        self.set_system_proxy(next).await?;
        Ok(next)
    }

    async fn set_tun(&self, enabled: bool) -> zbus::fdo::Result<()> {
        call_api(
            "patch_verge_config",
            json!({ "payload": { "enable_tun_mode": enabled } }),
        )
        .await?;
        Ok(())
    }

    async fn toggle_tun(&self) -> zbus::fdo::Result<bool> {
        let next = !self.tun_enabled().await;
        self.set_tun(next).await?;
        Ok(next)
    }

    async fn get_groups_json(&self) -> zbus::fdo::Result<String> {
        let view = call_api("get_proxy_view", json!({})).await?;
        let mut out = Vec::new();
        if let Some(groups) = view.get("groups").and_then(Value::as_array) {
            for g in groups {
                if g.get("hidden").and_then(Value::as_bool).unwrap_or(false) {
                    continue;
                }
                let name = g.get("name").and_then(Value::as_str).unwrap_or_default();
                let kind = g.get("type").and_then(Value::as_str).unwrap_or_default();
                let now = g.get("now").and_then(Value::as_str).unwrap_or_default();
                let members: Vec<&str> = g
                    .get("members")
                    .and_then(Value::as_array)
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|m| m.get("name").and_then(Value::as_str))
                            .collect()
                    })
                    .unwrap_or_default();
                out.push(json!({
                    "name": name,
                    "type": kind,
                    "now": now,
                    "members": members,
                }));
            }
        }
        Ok(Value::Array(out).to_string())
    }

    async fn select_node(&self, group: &str, node: &str) -> zbus::fdo::Result<()> {
        call_api(
            "switch_proxy_node",
            json!({ "group_name": group, "proxy_name": node, "unfix": false }),
        )
        .await?;
        let _ = call_api("record_selected_node", json!({ "group_name": group, "node": node })).await;
        Ok(())
    }

    async fn get_profiles_json(&self) -> zbus::fdo::Result<String> {
        let profiles = call_api("get_profiles", json!({})).await?;
        let current = profiles.get("current").and_then(Value::as_str).unwrap_or_default();
        let mut list = Vec::new();
        if let Some(items) = profiles.get("items").and_then(Value::as_array) {
            for item in items {
                let kind = item.get("type").and_then(Value::as_str).unwrap_or_default();
                if kind != "remote" && kind != "local" {
                    continue;
                }
                list.push(json!({
                    "uid": item.get("uid").and_then(Value::as_str).unwrap_or_default(),
                    "name": item.get("name").and_then(Value::as_str).unwrap_or_default(),
                    "type": kind,
                }));
            }
        }
        Ok(json!({ "current": current, "items": list }).to_string())
    }

    async fn select_profile(&self, uid: &str) -> zbus::fdo::Result<()> {
        call_api("patch_profiles_config", json!({ "profiles": { "current": uid } })).await?;
        Ok(())
    }

    fn show_window(&self) {
        let _ = ports::window().activate();
    }

    fn hide_window(&self) {
        let _ = ports::window().hide();
    }

    fn toggle_window(&self) {
        match ports::window().state() {
            WindowState::VisibleFocused | WindowState::VisibleUnfocused => {
                let _ = ports::window().hide();
            }
            WindowState::Minimized | WindowState::Hidden | WindowState::NotExist => {
                let _ = ports::window().activate();
            }
        }
    }

    fn quit(&self) {
        AsyncHandler::spawn(|| async {
            let _ = api::dispatch("exit_app", json!({})).await;
        });
    }
}

/// Starts the session D-Bus control service and the background traffic/tray-speed
/// telemetry task. Skipped in `--smoke` runs so concurrent smoke tests never
/// compete for the well-known name.
pub fn start(smoke: bool) {
    if smoke {
        return;
    }
    let telemetry = Arc::new(TelemetryState::new());
    if HANDLE
        .set(DbusServiceHandle {
            telemetry: Arc::clone(&telemetry),
        })
        .is_err()
    {
        return;
    }

    let telemetry_for_dbus = Arc::clone(&telemetry);
    AsyncHandler::spawn(move || async move {
        // Claim the well-known name only once backend startup is finished so
        // `clash-kde-ctl` and the Plasma plasmoid never observe half-booted state.
        while !telemetry.stopped.load(Ordering::Acquire) && !clash_core::boot::is_resolve_done() {
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        if telemetry.stopped.load(Ordering::Acquire) {
            return;
        }
        let control = ControlInterface {
            telemetry: telemetry_for_dbus,
        };
        let built = zbus::connection::Builder::session()
            // An instance that already owns the name keeps it. zbus asks for the
            // name so that a newcomer takes it over, which moved the plasmoid and
            // `clash-kde-ctl` to whichever instance started last and left the
            // other without a control interface for good.
            .map(|b| b.allow_name_replacements(false).replace_existing_names(false))
            .and_then(|b| b.name(BUS_NAME))
            .and_then(|b| b.serve_at(OBJECT_PATH, control));
        match built {
            Ok(builder) => match builder.build().await {
                Ok(connection) => {
                    tracing::info!("D-Bus control interface registered at {BUS_NAME} {OBJECT_PATH}");
                    // Hold the connection open until shutdown.
                    while !telemetry.stopped.load(Ordering::Acquire) {
                        tokio::time::sleep(Duration::from_secs(1)).await;
                    }
                    drop(connection);
                }
                Err(zbus::Error::NameTaken) => {
                    tracing::warn!("D-Bus control interface not registered: {BUS_NAME} is owned by another instance");
                }
                Err(error) => {
                    tracing::warn!("could not start D-Bus control service: {error}");
                }
            },
            Err(error) => {
                tracing::warn!("could not configure D-Bus control service: {error}");
            }
        }
    });

    if let Some(handle) = HANDLE.get() {
        let telemetry = Arc::clone(&handle.telemetry);
        AsyncHandler::spawn(move || telemetry_loop(telemetry));
    }
}

pub fn stop() {
    if let Some(handle) = HANDLE.get() {
        handle.telemetry.stopped.store(true, Ordering::Release);
    }
}

async fn telemetry_loop(telemetry: Arc<TelemetryState>) {
    // Wait until backend startup has completed so `mihomo_client::global()` is ready.
    while !telemetry.stopped.load(Ordering::Acquire) && !clash_core::boot::is_resolve_done() {
        tokio::time::sleep(Duration::from_millis(200)).await;
    }

    let mut last_label = String::new();
    while !telemetry.stopped.load(Ordering::Acquire) {
        let Some(client) = mihomo_client::global() else {
            tokio::time::sleep(Duration::from_secs(1)).await;
            continue;
        };
        let Ok(mut traffic_sub) = client.subscribe(StreamSpec::Traffic).await else {
            telemetry.up_rate.store(0, Ordering::Relaxed);
            telemetry.down_rate.store(0, Ordering::Relaxed);
            if !last_label.is_empty() {
                last_label.clear();
                adapters::set_tray_speed_label(String::new()).await;
            }
            tokio::time::sleep(Duration::from_secs(2)).await;
            continue;
        };

        // Best-effort memory stream alongside traffic.
        let mem_telemetry = Arc::clone(&telemetry);
        let mem_task = AsyncHandler::spawn(move || async move {
            if let Ok(mut mem_sub) = client.subscribe(StreamSpec::Memory).await {
                while !mem_telemetry.stopped.load(Ordering::Acquire) {
                    let Some(StreamEvent::Text(text)) = mem_sub.recv().await else {
                        break;
                    };
                    if let Ok(val) = serde_json::from_str::<Value>(&text)
                        && let Some(inuse) = val.get("inuse").and_then(Value::as_u64)
                    {
                        mem_telemetry.memory.store(inuse, Ordering::Relaxed);
                    }
                }
            }
        });

        while !telemetry.stopped.load(Ordering::Acquire) {
            let Some(StreamEvent::Text(text)) = traffic_sub.recv().await else {
                break;
            };
            let Ok(val) = serde_json::from_str::<Value>(&text) else {
                continue;
            };
            let up = val.get("up").and_then(Value::as_u64).unwrap_or(0);
            let down = val.get("down").and_then(Value::as_u64).unwrap_or(0);
            telemetry.up_rate.store(up, Ordering::Relaxed);
            telemetry.down_rate.store(down, Ordering::Relaxed);

            let speed_enabled = clash_core::api::get_verge_config()
                .await
                .ok()
                .and_then(|verge| verge.enable_tray_speed)
                .unwrap_or(false);
            let next_label = if speed_enabled {
                format!("↑{} ↓{}", format_compact_rate(up), format_compact_rate(down))
            } else {
                String::new()
            };
            if next_label != last_label {
                last_label = next_label.clone();
                adapters::set_tray_speed_label(next_label).await;
            }
        }
        mem_task.abort();
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}

/// Formats bytes/sec concisely for a panel tray label (e.g. `12K`, `3.4M`).
#[must_use]
pub fn format_compact_rate(bytes_per_sec: u64) -> String {
    if bytes_per_sec < 1024 {
        format!("{bytes_per_sec}B")
    } else if bytes_per_sec < 1024 * 1024 {
        format!("{:.0}K", bytes_per_sec as f64 / 1024.0)
    } else if bytes_per_sec < 1024 * 1024 * 1024 {
        format!("{:.1}M", bytes_per_sec as f64 / (1024.0 * 1024.0))
    } else {
        format!("{:.2}G", bytes_per_sec as f64 / (1024.0 * 1024.0 * 1024.0))
    }
}

#[cfg(test)]
mod tests {
    use super::format_compact_rate;

    #[test]
    fn formats_compact_rates_cleanly() {
        assert_eq!(format_compact_rate(512), "512B");
        assert_eq!(format_compact_rate(12_288), "12K");
        assert_eq!(format_compact_rate(3_670_016), "3.5M");
    }
}
