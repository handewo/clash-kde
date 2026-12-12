// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Command-line controller for a running `clash-kde` instance over its session
//! D-Bus interface (`io.github.handewo.clash_kde`, `/io/github/handewo/clash_kde/Control`).

use serde_json::Value;
use std::process::ExitCode;

#[zbus::proxy(
    interface = "io.github.handewo.clash_kde.Control",
    default_service = "io.github.handewo.clash_kde",
    default_path = "/io/github/handewo/clash_kde/Control"
)]
trait Control {
    fn get_status(&self) -> zbus::Result<String>;
    fn set_mode(&self, mode: &str) -> zbus::Result<()>;
    fn set_system_proxy(&self, enabled: bool) -> zbus::Result<()>;
    fn toggle_system_proxy(&self) -> zbus::Result<bool>;
    fn set_tun(&self, enabled: bool) -> zbus::Result<()>;
    fn toggle_tun(&self) -> zbus::Result<bool>;
    fn get_groups_json(&self) -> zbus::Result<String>;
    fn select_node(&self, group: &str, node: &str) -> zbus::Result<()>;
    fn get_profiles_json(&self) -> zbus::Result<String>;
    fn select_profile(&self, uid: &str) -> zbus::Result<()>;
    fn show_window(&self) -> zbus::Result<()>;
    fn hide_window(&self) -> zbus::Result<()>;
    fn toggle_window(&self) -> zbus::Result<()>;
    fn quit(&self) -> zbus::Result<()>;
}

const USAGE: &str = "\
Usage: clash-kde-ctl <COMMAND> [ARGS...]

Commands:
  status [--json]             Show core mode, proxy/TUN state, profile, and speeds
  mode [rule|global|direct]   Get or set outbound routing mode
  proxy [on|off|toggle]       Get, set, or toggle KDE system proxy
  tun [on|off|toggle]         Get, set, or toggle TUN mode
  groups [--json]             List proxy groups and selected nodes
  select <GROUP> <NODE>       Switch a proxy group to a node
  profiles [--json]           List configured profiles
  profile <UID>               Activate a profile by UID
  show | hide | toggle        Control the main window
  quit                        Gracefully quit Clash KDE";

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.is_empty() || matches!(args[0].as_str(), "-h" | "--help" | "help") {
        println!("{USAGE}");
        return ExitCode::SUCCESS;
    }

    let runtime = match tokio::runtime::Builder::new_current_thread().enable_all().build() {
        Ok(rt) => rt,
        Err(error) => {
            eprintln!("clash-kde-ctl: failed to initialize runtime: {error}");
            return ExitCode::FAILURE;
        }
    };

    match runtime.block_on(run(&args)) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("clash-kde-ctl: {error}");
            ExitCode::FAILURE
        }
    }
}

async fn run(args: &[String]) -> Result<(), String> {
    let connection = zbus::Connection::session()
        .await
        .map_err(|e| format!("cannot connect to D-Bus session bus: {e}"))?;
    let proxy = ControlProxy::new(&connection)
        .await
        .map_err(|e| format!("cannot create control proxy: {e}"))?;

    let cmd = args[0].as_str();
    let json_flag = args.iter().any(|a| a == "--json");

    match cmd {
        "status" => {
            let raw = proxy.get_status().await.map_err(no_instance)?;
            if json_flag {
                println!("{raw}");
            } else {
                let v: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
                println!(
                    "Mode: {}  |  Core: {} ({})  |  Profile: {}",
                    v["mode"].as_str().unwrap_or("-"),
                    v["runningMode"].as_str().unwrap_or("-"),
                    v["coreVersion"].as_str().unwrap_or("-"),
                    v["activeProfile"].as_str().unwrap_or("-")
                );
                println!(
                    "System Proxy: {}  |  TUN: {}  |  Up: {}  Down: {}",
                    if v["systemProxy"].as_bool().unwrap_or(false) {
                        "on"
                    } else {
                        "off"
                    },
                    if v["tunEnabled"].as_bool().unwrap_or(false) {
                        "on"
                    } else {
                        "off"
                    },
                    format_rate(v["upRate"].as_u64().unwrap_or(0)),
                    format_rate(v["downRate"].as_u64().unwrap_or(0)),
                );
            }
        }
        "mode" => {
            if let Some(next) = args.get(1) {
                proxy.set_mode(next).await.map_err(no_instance)?;
            } else {
                let raw = proxy.get_status().await.map_err(no_instance)?;
                let v: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
                println!("{}", v["mode"].as_str().unwrap_or("rule"));
            }
        }
        "proxy" => match args.get(1).map(String::as_str) {
            None => {
                let raw = proxy.get_status().await.map_err(no_instance)?;
                let v: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
                println!(
                    "{}",
                    if v["systemProxy"].as_bool().unwrap_or(false) {
                        "on"
                    } else {
                        "off"
                    }
                );
            }
            Some("on") => proxy.set_system_proxy(true).await.map_err(no_instance)?,
            Some("off") => proxy.set_system_proxy(false).await.map_err(no_instance)?,
            Some("toggle") => {
                let state = proxy.toggle_system_proxy().await.map_err(no_instance)?;
                println!("{}", if state { "on" } else { "off" });
            }
            Some(other) => return Err(format!("expected on|off|toggle, got {other:?}")),
        },
        "tun" => match args.get(1).map(String::as_str) {
            None => {
                let raw = proxy.get_status().await.map_err(no_instance)?;
                let v: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
                println!(
                    "{}",
                    if v["tunEnabled"].as_bool().unwrap_or(false) {
                        "on"
                    } else {
                        "off"
                    }
                );
            }
            Some("on") => proxy.set_tun(true).await.map_err(no_instance)?,
            Some("off") => proxy.set_tun(false).await.map_err(no_instance)?,
            Some("toggle") => {
                let state = proxy.toggle_tun().await.map_err(no_instance)?;
                println!("{}", if state { "on" } else { "off" });
            }
            Some(other) => return Err(format!("expected on|off|toggle, got {other:?}")),
        },
        "groups" => {
            let raw = proxy.get_groups_json().await.map_err(no_instance)?;
            if json_flag {
                println!("{raw}");
            } else {
                let groups: Vec<Value> = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
                for g in groups {
                    println!(
                        "{} [{}]: {}",
                        g["name"].as_str().unwrap_or("-"),
                        g["type"].as_str().unwrap_or("-"),
                        g["now"].as_str().unwrap_or("-")
                    );
                }
            }
        }
        "select" => {
            let group = args.get(1).ok_or("select requires <GROUP> <NODE>")?;
            let node = args.get(2).ok_or("select requires <GROUP> <NODE>")?;
            proxy.select_node(group, node).await.map_err(no_instance)?;
        }
        "profiles" => {
            let raw = proxy.get_profiles_json().await.map_err(no_instance)?;
            if json_flag {
                println!("{raw}");
            } else {
                let v: Value = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
                let current = v["current"].as_str().unwrap_or("");
                if let Some(items) = v["items"].as_array() {
                    for item in items {
                        let uid = item["uid"].as_str().unwrap_or("");
                        let mark = if uid == current { "*" } else { " " };
                        println!(
                            "{mark} {}  ({})  [{}]",
                            item["name"].as_str().unwrap_or(uid),
                            uid,
                            item["type"].as_str().unwrap_or("")
                        );
                    }
                }
            }
        }
        "profile" => {
            let uid = args.get(1).ok_or("profile requires <UID>")?;
            proxy.select_profile(uid).await.map_err(no_instance)?;
        }
        "show" => proxy.show_window().await.map_err(no_instance)?,
        "hide" => proxy.hide_window().await.map_err(no_instance)?,
        "toggle" => proxy.toggle_window().await.map_err(no_instance)?,
        "quit" => proxy.quit().await.map_err(no_instance)?,
        other => return Err(format!("unknown command {other:?} (try --help)")),
    }

    Ok(())
}

fn no_instance(error: zbus::Error) -> String {
    format!("could not reach Clash KDE on D-Bus (is clash-kde running?): {error}")
}

fn format_rate(bytes_per_sec: u64) -> String {
    if bytes_per_sec < 1024 {
        format!("{bytes_per_sec} B/s")
    } else if bytes_per_sec < 1024 * 1024 {
        format!("{:.1} KiB/s", bytes_per_sec as f64 / 1024.0)
    } else {
        format!("{:.1} MiB/s", bytes_per_sec as f64 / (1024.0 * 1024.0))
    }
}
