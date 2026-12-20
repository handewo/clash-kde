// Ported from Clash Verge Rev, `src-tauri/src/core/tray/mod.rs` (GPL-3.0-only).
//
// What the tray shows and what its entries do is upstream's. How it reaches
// the desktop is not: upstream built a toolkit menu on its main thread and
// found out what was clicked by parsing item ids. Here the tray is one
// `TraySnapshot` handed to the `tray` port, which reports typed ids back.

//! The system tray.

use super::handle;
use crate::config::{Config, IProfiles, IVerge};
use crate::constants::APP_NAME;
use crate::core::runstate::RUN_STATE;
use crate::core::tray::menu_def::{MenuTexts, TrayAction};
use crate::ports::{TrayEntry, TrayIcon, TrayIconKind, TrayItem, TrayItemId, TraySnapshot, tray};
use crate::runtime::AsyncHandler;
use crate::singleton;
use crate::utils::{dirs, help, window_manager::WindowManager};
use crate::{Type, feat, logging, logging_error};
use anyhow::Result;
use clash_verge_limiter::{Limiter, SystemClock, SystemLimiter};
use mihomo_client::models::Proxies;
use mihomo_client::models::Proxy;
use parking_lot::RwLock;
use std::collections::HashMap;
use std::sync::{Arc, LazyLock};
use std::time::Duration;
use tokio::fs;

mod menu_def;

const TRAY_CLICK_DEBOUNCE_MS: u64 = 300;

/// How long the core gets to answer when the menu lists its proxy groups.
const PROXY_FETCH_TIMEOUT: Duration = Duration::from_millis(1000);

/// The application's version as the tooltip shows it: `1.2.3`, or `1.2.3+4`
/// for a build with metadata (upstream kept only the first part of it).
static TOOLTIP_VERSION: LazyLock<std::string::String> = LazyLock::new(|| {
    let version = crate::platform_info::app_version();
    version.split_once('+').map_or_else(
        || version.clone(),
        |(main, rest)| format!("{main}+{}", rest.split('.').next().unwrap_or_default()),
    )
});

/// What the menu is built from.
struct TrayMenuOptions<'a> {
    mode: &'a str,
    system_proxy_enabled: bool,
    tun_mode_enabled: bool,
    include_proxy_groups: bool,
}

pub struct Tray {
    limiter: SystemLimiter,
    /// What the tray currently shows. Every change replaces a part of it and
    /// hands the whole of it to the port.
    snapshot: RwLock<TraySnapshot>,
}

impl Default for Tray {
    fn default() -> Self {
        Self {
            limiter: Limiter::new(Duration::from_millis(TRAY_CLICK_DEBOUNCE_MS), SystemClock),
            snapshot: RwLock::new(TraySnapshot {
                title: APP_NAME.to_owned(),
                ..TraySnapshot::default()
            }),
        }
    }
}

singleton!(Tray, TRAY);

impl Tray {
    fn new() -> Self {
        Self::default()
    }

    pub async fn init(&self) -> Result<()> {
        if handle::Handle::global().is_exiting() {
            logging!(debug, Type::Tray, "应用正在退出，跳过托盘初始化");
            return Ok(());
        }

        let verge = Config::verge().await.data_arc();
        let mut snapshot = self.snapshot.read().clone();
        fill_icon(&mut snapshot, &verge).await;
        fill_click(&mut snapshot, &verge);
        fill_tooltip(&mut snapshot).await;
        fill_menu(&mut snapshot, true).await;

        match self.publish(snapshot).await {
            Ok(()) => logging!(info, Type::Tray, "System tray created successfully"),
            Err(e) => logging!(
                warn,
                Type::Tray,
                "System tray creation failed: {e:#}, Application will continue running without tray icon",
            ),
        }
        Ok(())
    }

    pub async fn update_click_behavior(&self) -> Result<()> {
        if handle::Handle::global().is_exiting() {
            logging!(debug, Type::Tray, "应用正在退出，跳过托盘点击行为更新");
            return Ok(());
        }

        let verge = Config::verge().await.latest_arc();
        let mut snapshot = self.snapshot.read().clone();
        fill_click(&mut snapshot, &verge);
        self.publish(snapshot).await
    }

    pub async fn update_menu(&self) -> Result<()> {
        if handle::Handle::global().is_exiting() {
            logging!(debug, Type::Tray, "应用正在退出，跳过托盘菜单更新");
            return Ok(());
        }
        self.update_menu_internal(true).await
    }

    async fn update_menu_internal(&self, include_proxy_groups: bool) -> Result<()> {
        let mut snapshot = self.snapshot.read().clone();
        fill_menu(&mut snapshot, include_proxy_groups).await;
        self.publish(snapshot).await?;
        logging!(debug, Type::Tray, "托盘菜单更新成功");
        Ok(())
    }

    pub async fn update_icon(&self, verge: &IVerge) -> Result<()> {
        if handle::Handle::global().is_exiting() {
            logging!(debug, Type::Tray, "应用正在退出，跳过托盘图标更新");
            return Ok(());
        }

        let mut snapshot = self.snapshot.read().clone();
        fill_icon(&mut snapshot, verge).await;
        self.publish(snapshot).await
    }

    pub async fn update_tooltip(&self) -> Result<()> {
        if handle::Handle::global().is_exiting() {
            logging!(debug, Type::Tray, "应用正在退出，跳过托盘提示更新");
            return Ok(());
        }

        let mut snapshot = self.snapshot.read().clone();
        fill_tooltip(&mut snapshot).await;
        self.publish(snapshot).await
    }

    /// Brings the icon, the tooltip and the menu without its proxy groups up
    /// to date, in one step.
    pub async fn update_part(&self) -> Result<()> {
        if handle::Handle::global().is_exiting() {
            logging!(debug, Type::Tray, "应用正在退出，跳过托盘局部更新");
            return Ok(());
        }
        let verge = Config::verge().await.data_arc();
        let mut snapshot = self.snapshot.read().clone();
        fill_menu(&mut snapshot, false).await;
        fill_icon(&mut snapshot, &verge).await;
        fill_tooltip(&mut snapshot).await;
        self.publish(snapshot).await
    }

    pub async fn update_menu_and_icon(&self) {
        logging_error!(Type::Tray, self.update_menu().await);
        let verge = Config::verge().await.data_arc();
        logging_error!(Type::Tray, self.update_icon(&verge).await);
    }

    /// A click on the icon itself. Called by the tray port.
    pub fn on_activate(&self) {
        if !self.should_handle_tray_click() {
            return;
        }
        AsyncHandler::spawn(|| async move {
            // Upstream ignored the configured behaviour on Linux; it is
            // followed on every platform here.
            let configured = Config::verge().await.data_arc().tray_event.clone();
            let configured = configured.as_deref().unwrap_or("main_window");
            let action = TrayAction::from(configured);
            logging!(debug, Type::Tray, "tray event: {action:?}");
            match action {
                TrayAction::SystemProxy => {
                    let _ = feat::toggle_system_proxy().await;
                }
                TrayAction::TunMode => {
                    let _ = feat::toggle_tun_mode(None).await;
                }
                TrayAction::MainWindow => {
                    WindowManager::show_main_window().await;
                }
                // With `tray_menu` the host opens the menu itself; there is nothing to do.
                TrayAction::TrayMenu => {}
                TrayAction::Unknown => {
                    logging!(warn, Type::Tray, "invalid tray event: {configured}");
                }
            }
        });
    }

    /// An entry of the menu was chosen. Called by the tray port.
    pub fn on_menu_event(&self, id: TrayItemId) {
        if !self.should_handle_tray_click() {
            return;
        }
        AsyncHandler::spawn(move || async move {
            match id {
                TrayItemId::RuleMode => {
                    logging!(info, Type::ProxyMode, "Switch Proxy Mode To: rule");
                    let _ = feat::change_clash_mode("rule".into()).await;
                }
                TrayItemId::GlobalMode => {
                    logging!(info, Type::ProxyMode, "Switch Proxy Mode To: global");
                    let _ = feat::change_clash_mode("global".into()).await;
                }
                TrayItemId::DirectMode => {
                    logging!(info, Type::ProxyMode, "Switch Proxy Mode To: direct");
                    let _ = feat::change_clash_mode("direct".into()).await;
                }
                TrayItemId::Dashboard => {
                    logging!(info, Type::Tray, "托盘菜单点击: 打开窗口");
                    WindowManager::show_main_window().await;
                }
                TrayItemId::SystemProxy => {
                    let _ = feat::toggle_system_proxy().await;
                }
                TrayItemId::TunMode => {
                    feat::toggle_tun_mode(None).await;
                }
                TrayItemId::CloseAllConnections => {
                    if let Err(err) = handle::Handle::mihomo().close_all_connections().await {
                        logging!(error, Type::Tray, "Failed to close all connections from tray: {err}");
                    }
                }
                TrayItemId::CopyEnv => {
                    if let Err(err) = feat::copy_clash_env().await {
                        logging!(
                            error,
                            Type::Tray,
                            "Failed to copy proxy environment variables from tray: {err:#}"
                        );
                    }
                }
                TrayItemId::ConfDir => {
                    logging_error!(Type::Tray, help::open_app_dir());
                }
                TrayItemId::CoreDir => {
                    logging_error!(Type::Tray, help::open_core_dir());
                }
                TrayItemId::LogsDir => {
                    logging_error!(Type::Tray, help::open_logs_dir());
                }
                TrayItemId::AppLog => {
                    logging_error!(Type::Tray, help::open_app_latest_log());
                }
                TrayItemId::CoreLog => {
                    logging_error!(Type::Tray, help::open_core_latest_log().await);
                }
                TrayItemId::RestartClash => feat::restart_clash_core().await,
                TrayItemId::RestartApp => feat::restart_app().await,
                TrayItemId::Exit => {
                    feat::quit().await;
                }
                TrayItemId::Profile(profile_index) => {
                    feat::toggle_proxy_profile(profile_index.into()).await;
                }
                TrayItemId::Proxy { group, node } => {
                    if let Err(err) = feat::switch_proxy_node(&group, &node, false).await {
                        logging!(error, Type::Tray, "Failed to switch proxy: {err:#}");
                    }
                }
                // Entries that only hold others are never reported.
                TrayItemId::OutboundModes
                | TrayItemId::Profiles
                | TrayItemId::Proxies
                | TrayItemId::ProxyGroup(_)
                | TrayItemId::OpenDir
                | TrayItemId::More
                | TrayItemId::Version => {}
            }
        });
    }

    fn should_handle_tray_click(&self) -> bool {
        let allow = self.limiter.check();
        if !allow {
            logging!(debug, Type::Tray, "tray click rate limited");
        }
        allow
    }

    async fn publish(&self, snapshot: TraySnapshot) -> Result<()> {
        *self.snapshot.write() = snapshot.clone();
        tray().set_snapshot(Arc::new(snapshot)).await
    }
}

/// A plain entry.
fn item(id: TrayItemId, label: impl Into<std::string::String>) -> TrayEntry {
    TrayEntry::Item(TrayItem {
        id,
        label: label.into(),
        enabled: true,
        checked: None,
        children: None,
    })
}

/// An entry that can be ticked.
fn check_item(id: TrayItemId, label: impl Into<std::string::String>, enabled: bool, checked: bool) -> TrayEntry {
    TrayEntry::Item(TrayItem {
        id,
        label: label.into(),
        enabled,
        checked: Some(checked),
        children: None,
    })
}

/// An entry that holds other entries.
fn submenu(id: TrayItemId, label: impl Into<std::string::String>, children: Vec<TrayEntry>) -> TrayEntry {
    TrayEntry::Item(TrayItem {
        id,
        label: label.into(),
        enabled: true,
        checked: None,
        children: Some(children),
    })
}

async fn fill_icon(snapshot: &mut TraySnapshot, verge: &IVerge) {
    let tun_mode = verge.enable_tun_mode.unwrap_or(false) && RUN_STATE.state().tun_capable();
    let system_mode = verge.enable_system_proxy.unwrap_or(false);
    let kind = if tun_mode {
        TrayIconKind::Tun
    } else if system_mode {
        TrayIconKind::SysProxy
    } else {
        TrayIconKind::Common
    };

    let (custom_enabled, icon_name) = match kind {
        TrayIconKind::Common => (verge.common_tray_icon.unwrap_or(false), "common"),
        TrayIconKind::SysProxy => (verge.sysproxy_tray_icon.unwrap_or(false), "sysproxy"),
        TrayIconKind::Tun => (verge.tun_tray_icon.unwrap_or(false), "tun"),
    };

    // The user's own icon for that state, when there is one; the port knows
    // the application's.
    let custom = if custom_enabled
        && let Ok(Some(path)) = dirs::find_target_icons(icon_name)
        && let Ok(data) = fs::read(path).await
    {
        Some(Arc::from(data))
    } else {
        None
    };

    snapshot.icon = Some(TrayIcon { kind, custom });
}

fn fill_click(snapshot: &mut TraySnapshot, verge: &IVerge) {
    let tray_event = TrayAction::from(verge.tray_event.as_deref().unwrap_or("main_window"));
    snapshot.menu_on_activate = tray_event == TrayAction::TrayMenu;
}

async fn fill_tooltip(snapshot: &mut TraySnapshot) {
    let verge = Config::verge().await.latest_arc();
    let system_proxy = verge.enable_system_proxy.unwrap_or(false);
    let tun_mode = verge.enable_tun_mode.unwrap_or(false) && RUN_STATE.state().tun_capable();

    let mut current_profile_name = "None".into();
    {
        let profiles = Config::profiles().await;
        let profiles = profiles.latest_arc();
        if let Some(current_profile_uid) = profiles.current.as_ref()
            && let Ok(profile) = profiles.get_item(current_profile_uid)
        {
            current_profile_name = match &profile.name {
                Some(profile_name) => profile_name.to_string(),
                None => current_profile_name,
            };
        }
    }

    let switch_str = |flag: bool| {
        if flag { "on" } else { "off" }
    };

    snapshot.tooltip = format!(
        "{} {}\n{}: {}\n{}: {}\n{}: {}",
        APP_NAME,
        *TOOLTIP_VERSION,
        clash_verge_i18n::t!("tray.tooltip.systemProxy"),
        switch_str(system_proxy),
        clash_verge_i18n::t!("tray.tooltip.tun"),
        switch_str(tun_mode),
        clash_verge_i18n::t!("tray.tooltip.profile"),
        current_profile_name
    );
}

async fn fill_menu(snapshot: &mut TraySnapshot, include_proxy_groups: bool) {
    let fetch_proxy_groups = include_proxy_groups
        && Config::verge()
            .await
            .latest_arc()
            .tray_proxy_groups_display_mode
            .as_deref()
            != Some("disable");

    // TODO: should update tray menu again when it was timeout error
    let (proxy_nodes_data, runtime_proxy_groups_order) = if fetch_proxy_groups {
        let proxy_nodes_data = tokio::time::timeout(PROXY_FETCH_TIMEOUT, handle::Handle::mihomo().get_proxies())
            .await
            .map_or(None, |res| res.ok());

        let runtime = Config::runtime().await.latest_arc();
        let runtime_proxy_groups_order = runtime.config.as_ref().map(|config| {
            config
                .get("proxy-groups")
                .and_then(|groups| groups.as_sequence())
                .map_or_default(|groups| {
                    groups
                        .iter()
                        .filter_map(|group| group.get("name"))
                        .filter_map(|name| name.as_str())
                        .enumerate()
                        .map(|(index, name)| (name.into(), index))
                        .collect::<HashMap<std::string::String, usize>>()
                })
        });

        (proxy_nodes_data, runtime_proxy_groups_order)
    } else {
        (None, None)
    };

    let clash = Config::clash().await.latest_arc();
    let verge = Config::verge().await.latest_arc();
    let profiles = Config::profiles().await.latest_arc();

    let mode = clash.0.get("mode").and_then(|mode| mode.as_str()).unwrap_or("rule");
    snapshot.menu = build_menu(
        &TrayMenuOptions {
            mode,
            system_proxy_enabled: verge.enable_system_proxy.unwrap_or(false),
            tun_mode_enabled: verge.enable_tun_mode.unwrap_or(false),
            include_proxy_groups,
        },
        &verge,
        &profiles,
        runtime_proxy_groups_order.as_ref(),
        proxy_nodes_data.as_ref(),
    );
}

fn build_menu(
    options: &TrayMenuOptions<'_>,
    verge_settings: &IVerge,
    profiles_config: &IProfiles,
    proxy_group_order_map: Option<&HashMap<std::string::String, usize>>,
    proxy_nodes_data: Option<&Proxies>,
) -> Vec<TrayEntry> {
    let current_proxy_mode = options.mode;
    let tun_mode_available = RUN_STATE.state().tun_capable();

    let tray_proxy_groups_display_mode = verge_settings
        .tray_proxy_groups_display_mode
        .as_deref()
        .unwrap_or("default");
    let include_proxy_groups =
        options.include_proxy_groups && verge_settings.tray_proxy_groups_display_mode.as_deref() != Some("disable");

    let show_outbound_modes_inline = verge_settings.tray_inline_outbound_modes.unwrap_or(false);

    let version = crate::platform_info::app_version();

    let texts = MenuTexts::new();

    let profile_entries: Vec<TrayEntry> = profiles_config
        .profiles_preview()
        .unwrap_or_default()
        .into_iter()
        .map(|profile| {
            check_item(
                TrayItemId::Profile(profile.uid.to_string()),
                profile.name.to_string(),
                true,
                profile.is_current,
            )
        })
        .collect();

    let rule_mode = check_item(
        TrayItemId::RuleMode,
        texts.rule_mode,
        true,
        current_proxy_mode == "rule",
    );
    let global_mode = check_item(
        TrayItemId::GlobalMode,
        texts.global_mode,
        true,
        current_proxy_mode == "global",
    );
    let direct_mode = check_item(
        TrayItemId::DirectMode,
        texts.direct_mode,
        true,
        current_proxy_mode == "direct",
    );

    let profiles = submenu(TrayItemId::Profiles, texts.profiles, profile_entries);

    let proxy_groups = if include_proxy_groups {
        proxy_group_entries(proxy_nodes_data, current_proxy_mode, proxy_group_order_map)
    } else {
        Vec::new()
    };
    let proxy_entries: Vec<TrayEntry> = match tray_proxy_groups_display_mode {
        // One submenu that holds the groups.
        "default" if !proxy_groups.is_empty() => vec![submenu(TrayItemId::Proxies, texts.proxies, proxy_groups)],
        // The groups where the submenu would be.
        "inline" => proxy_groups,
        _ => Vec::new(),
    };

    let system_proxy = check_item(
        TrayItemId::SystemProxy,
        texts.system_proxy,
        true,
        options.system_proxy_enabled,
    );
    let tun_mode = check_item(
        TrayItemId::TunMode,
        texts.tun_mode,
        tun_mode_available,
        options.tun_mode_enabled,
    );

    let open_dir = submenu(
        TrayItemId::OpenDir,
        texts.open_dir,
        vec![
            item(TrayItemId::ConfDir, texts.conf_dir),
            item(TrayItemId::CoreDir, texts.core_dir),
            item(TrayItemId::LogsDir, texts.logs_dir),
            item(TrayItemId::AppLog, texts.app_log),
            item(TrayItemId::CoreLog, texts.core_log),
        ],
    );

    let more = submenu(
        TrayItemId::More,
        texts.more,
        vec![
            item(TrayItemId::CopyEnv, texts.copy_env),
            item(TrayItemId::CloseAllConnections, texts.close_all_connections),
            item(TrayItemId::RestartClash, texts.restart_clash),
            item(TrayItemId::RestartApp, texts.restart_app),
            item(TrayItemId::Version, format!("{} {version}", texts.verge_version)),
        ],
    );

    let quit = item(TrayItemId::Exit, texts.exit);

    // A click on the icon opens the window, so an entry for the window would
    // say the same thing twice. It is in the menu only when the click is set to
    // do something else: there it is the way to the window from the tray.
    let mut menu: Vec<TrayEntry> = Vec::new();
    if TrayAction::from(verge_settings.tray_event.as_deref().unwrap_or("main_window")) != TrayAction::MainWindow {
        menu.extend([item(TrayItemId::Dashboard, texts.dashboard), TrayEntry::Separator]);
    }

    if show_outbound_modes_inline {
        menu.extend([rule_mode, global_mode, direct_mode]);
    } else {
        let current_mode_text = match current_proxy_mode {
            "global" => clash_verge_i18n::t!("tray.global"),
            "direct" => clash_verge_i18n::t!("tray.direct"),
            _ => clash_verge_i18n::t!("tray.rule"),
        };
        menu.push(submenu(
            TrayItemId::OutboundModes,
            format!("{} ({})", texts.outbound_modes, current_mode_text),
            vec![rule_mode, global_mode, direct_mode],
        ));
    }

    menu.extend([TrayEntry::Separator, profiles]);
    menu.extend(proxy_entries);
    menu.extend([
        TrayEntry::Separator,
        system_proxy,
        tun_mode,
        TrayEntry::Separator,
        open_dir,
        more,
        TrayEntry::Separator,
        quit,
    ]);

    menu
}

/// One submenu per proxy group, in the order of the running configuration.
fn proxy_group_entries(
    proxy_nodes_data: Option<&Proxies>,
    proxy_mode: &str,
    proxy_group_order_map: Option<&HashMap<std::string::String, usize>>,
) -> Vec<TrayEntry> {
    let mut submenus: Vec<(std::string::String, usize, TrayEntry)> = Vec::new();

    // TODO: 应用启动时，内核还未启动完全，无法获取代理节点信息
    if let Some(proxy_nodes_data) = proxy_nodes_data {
        for (group_name, group_data) in proxy_nodes_data.proxies.iter() {
            let should_show = match proxy_mode {
                "global" => group_name == "GLOBAL",
                _ => group_name != "GLOBAL",
            } && !group_data.hidden.unwrap_or_default();

            if !should_show {
                continue;
            }

            let Some(all_proxies) = group_data.all.as_ref() else {
                continue;
            };

            let now_proxy = group_data.now.as_deref().unwrap_or_default();

            let group_entries: Vec<TrayEntry> = all_proxies
                .iter()
                .map(|proxy_str| {
                    TrayEntry::Item(ticked_proxy_item(
                        proxy_nodes_data,
                        group_name,
                        proxy_str,
                        *proxy_str == now_proxy,
                    ))
                })
                .collect();

            if group_entries.is_empty() {
                continue;
            }

            let insertion_index = submenus.len();
            submenus.push((
                group_name.clone(),
                insertion_index,
                submenu(
                    TrayItemId::ProxyGroup(group_name.clone()),
                    group_name.clone(),
                    group_entries,
                ),
            ));
        }

        if let Some(order_map) = proxy_group_order_map {
            submenus.sort_by(|(name_a, original_index_a, _), (name_b, original_index_b, _)| {
                match (order_map.get(name_a), order_map.get(name_b)) {
                    (Some(index_a), Some(index_b)) => index_a.cmp(index_b),
                    (Some(_), None) => std::cmp::Ordering::Less,
                    (None, Some(_)) => std::cmp::Ordering::Greater,
                    (None, None) => original_index_a.cmp(original_index_b),
                }
            });
        }
    }

    submenus.into_iter().map(|(_, _, entry)| entry).collect()
}

/// A proxy of a group: its name, then its delay.
fn ticked_proxy_item(proxy_nodes_data: &Proxies, group: &str, proxy: &str, is_selected: bool) -> TrayItem {
    let delay_text = proxy_nodes_data.proxies.get(proxy).and_then(delay_of).map_or_else(
        || "-ms".into(),
        |delay| match delay {
            0 => "-ms".into(),
            delay if delay >= 10000 => "-ms".into(),
            _ => format!("{delay}ms"),
        },
    );

    TrayItem {
        id: TrayItemId::Proxy {
            group: group.to_owned(),
            node: proxy.to_owned(),
        },
        label: format!("{proxy}   | {delay_text}"),
        enabled: true,
        checked: Some(is_selected),
        children: None,
    }
}

/// The delay of the latest measurement of a proxy.
fn delay_of(proxy: &Proxy) -> Option<u16> {
    proxy.history.last().map(|history| history.delay)
}
