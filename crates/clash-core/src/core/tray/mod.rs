// Ported from Clash Verge Rev, `src-tauri/src/core/tray/mod.rs` (GPL-3.0-only).
//
// What the tray shows and what its entries do is upstream's, with changes
// of this app's own, all in `build_menu`: the entry for the window is
// left out when a click on the icon opens it; the outbound modes are radio
// buttons in the main menu instead of a submenu; and the only submenu left is
// the one for the profiles. The proxy groups are not listed in the tray, and
// what upstream kept under "More" (restarting the core and the application)
// and under "Open Directory" (the configuration directory and the log
// directory) lies in the main menu. Every entry of the main menu has a picture
// beside it (`menu_def::MenuIcons`): an icon of the desktop's icon theme or,
// for Rule Mode, a drawing of the application's own. The profiles in their
// submenu have none. How it reaches the
// desktop is not upstream's either: upstream built a toolkit menu on its main
// thread and found out what was clicked by parsing item ids. Here the tray is
// one `TraySnapshot` handed to the `tray` port, which reports typed ids back.

//! The system tray.

use super::handle;
use crate::config::{Config, IProfiles, IVerge};
use crate::constants::APP_NAME;
use crate::core::runstate::RUN_STATE;
use crate::core::tray::menu_def::{MenuIcons, MenuTexts, TrayAction};
use crate::ports::{TrayEntry, TrayEntryIcon, TrayIcon, TrayIconKind, TrayItem, TrayItemId, TraySnapshot, texts, tray};
use crate::runtime::AsyncHandler;
use crate::singleton;
use crate::utils::{dirs, help, window_manager::WindowManager};
use crate::{Type, feat, logging, logging_error};
use anyhow::Result;
use clash_verge_limiter::{Limiter, SystemClock, SystemLimiter};
use parking_lot::RwLock;
use std::sync::{Arc, LazyLock};
use std::time::Duration;
use tokio::fs;

mod menu_def;

pub use menu_def::{OWN_OPEN_CONFIGURATION, OWN_OPEN_LOGS, OWN_RESTART_CORE};

const TRAY_CLICK_DEBOUNCE_MS: u64 = 300;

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
        fill_menu(&mut snapshot).await;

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
        let mut snapshot = self.snapshot.read().clone();
        fill_menu(&mut snapshot).await;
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

    /// Brings the icon, the tooltip and the menu up to date, in one step.
    pub async fn update_part(&self) -> Result<()> {
        if handle::Handle::global().is_exiting() {
            logging!(debug, Type::Tray, "应用正在退出，跳过托盘局部更新");
            return Ok(());
        }
        let verge = Config::verge().await.data_arc();
        let mut snapshot = self.snapshot.read().clone();
        fill_menu(&mut snapshot).await;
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
                TrayItemId::ConfDir => {
                    logging_error!(Type::Tray, help::open_app_dir());
                }
                TrayItemId::LogsDir => {
                    logging_error!(Type::Tray, help::open_logs_dir());
                }
                TrayItemId::RestartClash => feat::restart_clash_core().await,
                TrayItemId::RestartApp => feat::restart_app().await,
                TrayItemId::Exit => {
                    feat::quit().await;
                }
                TrayItemId::Profile(profile_index) => {
                    feat::toggle_proxy_profile(profile_index.into()).await;
                }
                // The entry that only holds others is never reported.
                TrayItemId::Profiles => {}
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

/// One entry, by what tells it apart.
fn tray_item(
    id: TrayItemId,
    label: impl Into<std::string::String>,
    icon: Option<TrayEntryIcon>,
    enabled: bool,
    checked: Option<bool>,
    children: Option<Vec<TrayEntry>>,
) -> TrayItem {
    TrayItem {
        id,
        label: label.into(),
        enabled,
        checked,
        children,
        icon,
    }
}

/// A plain entry.
fn item(id: TrayItemId, label: impl Into<std::string::String>, icon: TrayEntryIcon) -> TrayEntry {
    TrayEntry::Item(tray_item(id, label, Some(icon), true, None, None))
}

/// An entry that can be ticked.
fn check_item(
    id: TrayItemId,
    label: impl Into<std::string::String>,
    icon: TrayEntryIcon,
    enabled: bool,
    checked: bool,
) -> TrayEntry {
    TrayEntry::Item(tray_item(id, label, Some(icon), enabled, Some(checked), None))
}

/// An entry that can be ticked and has no icon beside it.
fn bare_check_item(id: TrayItemId, label: impl Into<std::string::String>, checked: bool) -> TrayEntry {
    TrayEntry::Item(tray_item(id, label, None, true, Some(checked), None))
}

/// One entry of a group of which exactly one is chosen; see [`TrayEntry::RadioGroup`].
fn radio_item(id: TrayItemId, label: impl Into<std::string::String>, icon: TrayEntryIcon, selected: bool) -> TrayItem {
    tray_item(id, label, Some(icon), true, Some(selected), None)
}

/// An entry that holds other entries.
fn submenu(
    id: TrayItemId,
    label: impl Into<std::string::String>,
    icon: TrayEntryIcon,
    children: Vec<TrayEntry>,
) -> TrayEntry {
    TrayEntry::Item(tray_item(id, label, Some(icon), true, None, Some(children)))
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

async fn fill_menu(snapshot: &mut TraySnapshot) {
    let clash = Config::clash().await.latest_arc();
    let verge = Config::verge().await.latest_arc();
    let profiles = Config::profiles().await.latest_arc();

    let mode = clash.0.get("mode").and_then(|mode| mode.as_str()).unwrap_or("rule");
    // The texts of the application's own for the entries, in the language of
    // the interface: it says restarting the core as its Settings do, and
    // calls the two folders "Open Configuration" and "Open Logs".
    let own = OwnMenuTexts::in_language(verge.language.as_deref().unwrap_or("auto"));
    snapshot.menu = build_menu(
        &TrayMenuOptions {
            mode,
            system_proxy_enabled: verge.enable_system_proxy.unwrap_or(false),
            tun_mode_enabled: verge.enable_tun_mode.unwrap_or(false),
        },
        &verge,
        &profiles,
        &own,
    );
}

/// The texts of the application's own for entries of the menu.
#[derive(Debug, Default)]
struct OwnMenuTexts {
    restart_core: Option<std::string::String>,
    open_configuration: Option<std::string::String>,
    open_logs: Option<std::string::String>,
}

impl OwnMenuTexts {
    /// Asks for each through the `texts` port in `language`, the one the
    /// setting names ("auto" follows the system).
    fn in_language(language: &str) -> Self {
        Self {
            restart_core: texts().text(language, OWN_RESTART_CORE),
            open_configuration: texts().text(language, OWN_OPEN_CONFIGURATION),
            open_logs: texts().text(language, OWN_OPEN_LOGS),
        }
    }
}

/// `own` holds the application's own texts for the entries, where it has them:
/// one stands in for the catalogue's. Without one the entry says what Clash
/// Verge Rev's catalogue does.
fn build_menu(
    options: &TrayMenuOptions<'_>,
    verge_settings: &IVerge,
    profiles_config: &IProfiles,
    own: &OwnMenuTexts,
) -> Vec<TrayEntry> {
    let current_proxy_mode = options.mode;
    let tun_mode_available = RUN_STATE.state().tun_capable();

    let catalogue = MenuTexts::new();
    let texts = MenuTexts {
        restart_clash: own
            .restart_core
            .clone()
            .map_or(catalogue.restart_clash, std::borrow::Cow::Owned),
        conf_dir: own
            .open_configuration
            .clone()
            .map_or(catalogue.conf_dir, std::borrow::Cow::Owned),
        logs_dir: own
            .open_logs
            .clone()
            .map_or(catalogue.logs_dir, std::borrow::Cow::Owned),
        ..catalogue
    };
    let icons = MenuIcons::new();

    let profile_entries: Vec<TrayEntry> = profiles_config
        .profiles_preview()
        .unwrap_or_default()
        .into_iter()
        // No icon beside a profile: they are told apart by their names.
        .map(|profile| {
            bare_check_item(
                TrayItemId::Profile(profile.uid.to_string()),
                profile.name.to_string(),
                profile.is_current,
            )
        })
        .collect();

    // The outbound modes are one choice of three, so they are radio buttons
    // in the main menu, with the current one chosen.
    let outbound_modes = TrayEntry::RadioGroup(vec![
        radio_item(
            TrayItemId::RuleMode,
            texts.rule_mode,
            icons.rule_mode,
            current_proxy_mode == "rule",
        ),
        radio_item(
            TrayItemId::GlobalMode,
            texts.global_mode,
            icons.global_mode,
            current_proxy_mode == "global",
        ),
        radio_item(
            TrayItemId::DirectMode,
            texts.direct_mode,
            icons.direct_mode,
            current_proxy_mode == "direct",
        ),
    ]);

    let profiles = submenu(TrayItemId::Profiles, texts.profiles, icons.profiles, profile_entries);

    let system_proxy = check_item(
        TrayItemId::SystemProxy,
        texts.system_proxy,
        icons.system_proxy,
        true,
        options.system_proxy_enabled,
    );
    let tun_mode = check_item(
        TrayItemId::TunMode,
        texts.tun_mode,
        icons.tun_mode,
        tun_mode_available,
        options.tun_mode_enabled,
    );

    let quit = item(TrayItemId::Exit, texts.exit, icons.exit);

    // A click on the icon opens the window, so an entry for the window would
    // say the same thing twice. It is in the menu only when the click is set to
    // do something else: there it is the way to the window from the tray.
    let mut menu: Vec<TrayEntry> = Vec::new();
    if TrayAction::from(verge_settings.tray_event.as_deref().unwrap_or("main_window")) != TrayAction::MainWindow {
        menu.extend([
            item(TrayItemId::Dashboard, texts.dashboard, icons.dashboard),
            TrayEntry::Separator,
        ]);
    }

    menu.extend([outbound_modes, TrayEntry::Separator, profiles]);
    // The switches, the two ways of restarting and the two folders come each
    // in a group of their own, with a line between the groups.
    menu.extend([
        TrayEntry::Separator,
        system_proxy,
        tun_mode,
        TrayEntry::Separator,
        item(TrayItemId::RestartClash, texts.restart_clash, icons.restart_clash),
        item(TrayItemId::RestartApp, texts.restart_app, icons.restart_app),
        TrayEntry::Separator,
        item(TrayItemId::ConfDir, texts.conf_dir, icons.conf_dir),
        item(TrayItemId::LogsDir, texts.logs_dir, icons.logs_dir),
        TrayEntry::Separator,
        quit,
    ]);

    menu
}

#[cfg(test)]
#[allow(clippy::expect_used)]
mod tests {
    use super::{OwnMenuTexts, TrayMenuOptions, build_menu};
    use crate::config::{IProfiles, IVerge};
    use crate::ports::{TrayEntry, TrayEntryIcon, TrayItem, TrayItemId};
    use clash_verge_profile::PrfItem;

    fn options(mode: &'static str, system_proxy_enabled: bool) -> TrayMenuOptions<'static> {
        TrayMenuOptions {
            mode,
            system_proxy_enabled,
            tun_mode_enabled: false,
        }
    }

    /// The menu entry by entry: a radio group by its members, an entry by its id
    /// (`+` for a submenu), a line between entries as `|`.
    fn shape(menu: &[TrayEntry]) -> Vec<std::string::String> {
        menu.iter()
            .flat_map(|entry| match entry {
                TrayEntry::Separator => vec!["|".to_owned()],
                TrayEntry::RadioGroup(items) => items.iter().map(|item| format!("{:?}", item.id)).collect(),
                TrayEntry::Item(item) => vec![format!(
                    "{:?}{}",
                    item.id,
                    if item.children.is_some() { "+" } else { "" }
                )],
            })
            .collect()
    }

    /// The picture beside every entry in the order of the menu, as text: a
    /// theme's icon by its name, a drawing of the application's own as
    /// `own: its name`; empty for an entry without one and for a line.
    fn pictures(menu: &[TrayEntry]) -> Vec<std::string::String> {
        let text = |icon: Option<TrayEntryIcon>| match icon {
            Some(TrayEntryIcon::Theme(name)) => (*name).to_owned(),
            Some(TrayEntryIcon::Own(name)) => format!("own: {name}"),
            None => std::string::String::new(),
        };
        menu.iter()
            .flat_map(|entry| match entry {
                TrayEntry::Separator => vec![std::string::String::new()],
                TrayEntry::RadioGroup(items) => items.iter().map(|item| text(item.icon)).collect(),
                TrayEntry::Item(item) => vec![text(item.icon)],
            })
            .collect()
    }

    /// The picture beside the entry with this id, wherever it lies: on its own
    /// or among the outbound modes.
    fn picture_of(menu: &[TrayEntry], id: &TrayItemId) -> Option<TrayEntryIcon> {
        menu.iter()
            .flat_map(|entry| match entry {
                TrayEntry::Item(item) => vec![item],
                TrayEntry::RadioGroup(items) => items.iter().collect(),
                TrayEntry::Separator => Vec::new(),
            })
            .find(|item| item.id == *id)
            .and_then(|item| item.icon)
    }

    fn entry(menu: &[TrayEntry], id: TrayItemId) -> &TrayItem {
        menu.iter()
            .find_map(|entry| match entry {
                TrayEntry::Item(item) if item.id == id => Some(item),
                _ => None,
            })
            .expect("the entry is in the menu")
    }

    /// The members of the radio group at `index` of the menu; none when another entry lies there.
    fn radio_group(menu: &[TrayEntry], index: usize) -> &[TrayItem] {
        match &menu[index] {
            TrayEntry::RadioGroup(items) => items,
            _ => &[],
        }
    }

    /// The menu the user asked for on 2026-12-27: the outbound modes, the
    /// profiles (the one submenu), the two switches, restarting the core and
    /// the application, a line, the configuration and the log directory, a
    /// line, and Exit. Nothing under "More", "Open Directory" or the proxies.
    #[test]
    fn the_menu_has_the_wanted_entries_and_no_submenu_but_the_profiles() {
        let wanted = [
            "RuleMode",
            "GlobalMode",
            "DirectMode",
            "|",
            "Profiles+",
            "|",
            "SystemProxy",
            "TunMode",
            "|",
            "RestartClash",
            "RestartApp",
            "|",
            "ConfDir",
            "LogsDir",
            "|",
            "Exit",
        ];
        let menu = build_menu(
            &options("global", true),
            &IVerge::default(),
            &IProfiles::default(),
            &OwnMenuTexts::default(),
        );
        assert_eq!(shape(&menu), wanted);

        // The entry for the window comes first when a click on the icon does not open it.
        let verge = IVerge {
            tray_event: Some("tray_menu".into()),
            ..Default::default()
        };
        let menu_with_window = build_menu(
            &options("rule", false),
            &verge,
            &IProfiles::default(),
            &OwnMenuTexts::default(),
        );
        let mut wanted_with_window = vec!["Dashboard".to_owned(), "|".to_owned()];
        wanted_with_window.extend(wanted.iter().map(ToString::to_string));
        assert_eq!(shape(&menu_with_window), wanted_with_window);

        // The switches and the modes show the state they were given.
        let on: Vec<_> = radio_group(&menu, 0)
            .iter()
            .filter(|item| item.checked == Some(true))
            .map(|item| &item.id)
            .collect();
        assert_eq!(on, vec![&TrayItemId::GlobalMode]);
        assert_eq!(entry(&menu, TrayItemId::SystemProxy).checked, Some(true));
        assert_eq!(entry(&menu, TrayItemId::TunMode).checked, Some(false));
    }

    /// Every entry of the main menu has a picture beside it, each one of its
    /// own but the two folders (which share one): Rule Mode a drawing of the
    /// application's own, the others icons of the theme. A profile in the
    /// Profiles submenu has none.
    #[test]
    fn every_entry_of_the_main_menu_has_a_picture_and_a_profile_none() {
        let wanted = [
            "own: rules",
            "globe",
            "network-wired",
            "",
            "document-multiple",
            "",
            "preferences-system-network-proxy",
            "network-vpn",
            "",
            "system-reboot",
            "view-refresh",
            "",
            "folder-open",
            "folder-open",
            "",
            "application-exit",
        ];
        let profiles = IProfiles {
            items: Some(vec![
                PrfItem {
                    uid: Some("one".into()),
                    name: Some("One".into()),
                    ..Default::default()
                },
                PrfItem {
                    uid: Some("two".into()),
                    name: Some("Two".into()),
                    ..Default::default()
                },
            ]),
            ..Default::default()
        };
        let menu = build_menu(
            &options("rule", false),
            &IVerge::default(),
            &profiles,
            &OwnMenuTexts::default(),
        );
        assert_eq!(pictures(&menu), wanted);
        assert!(
            wanted.iter().all(|icon| !icon.ends_with("-symbolic")),
            "the names of the theme are its plain ones, which every tray host looks up"
        );

        // Rule Mode's is the application's own drawing, the one its sidebar shows for rules.
        assert_eq!(
            picture_of(&menu, &TrayItemId::RuleMode),
            Some(TrayEntryIcon::Own("rules"))
        );

        // No two entries of the main menu share an icon but the two folders,
        // which have one by the user's word (2026-12-27): the rest are told
        // apart by theirs.
        let all: Vec<_> = wanted.iter().filter(|icon| !icon.is_empty()).collect();
        let mut own = all.clone();
        let folder = own
            .iter()
            .position(|icon| **icon == "folder-open")
            .expect("the configuration directory has a folder");
        own.remove(folder);
        own.sort();
        own.dedup();
        assert_eq!(own.len(), all.len() - 1);

        // A profile in the submenu has none: it is told apart by its name, and keeps its state.
        let profiles = entry(&menu, TrayItemId::Profiles);
        let entries = profiles.children.as_deref().expect("the profiles hold a submenu");
        let listed: Vec<_> = entries
            .iter()
            .map(|entry| match entry {
                TrayEntry::Item(TrayItem {
                    label, icon, checked, ..
                }) => (label.as_str(), *icon, *checked),
                TrayEntry::RadioGroup(_) | TrayEntry::Separator => ("", None, None),
            })
            .collect();
        assert_eq!(listed, [("One", None, Some(false)), ("Two", None, Some(false))]);
    }

    /// Where the application has a text of its own for an entry, the entry says
    /// it; without one, what the catalogue does.
    #[test]
    fn an_entry_says_what_the_application_does_where_it_has_a_text_of_its_own() {
        let own = build_menu(
            &options("rule", false),
            &IVerge::default(),
            &IProfiles::default(),
            &OwnMenuTexts {
                restart_core: Some("Restart Core".to_owned()),
                open_configuration: Some("Open Configuration".to_owned()),
                open_logs: Some("Open Logs".to_owned()),
            },
        );
        let labels: Vec<_> = [TrayItemId::RestartClash, TrayItemId::ConfDir, TrayItemId::LogsDir]
            .iter()
            .map(|id| entry(&own, id.clone()).label.clone())
            .collect();
        assert_eq!(labels, ["Restart Core", "Open Configuration", "Open Logs"]);

        let catalogue = build_menu(
            &options("rule", false),
            &IVerge::default(),
            &IProfiles::default(),
            &OwnMenuTexts::default(),
        );
        assert_eq!(
            entry(&catalogue, TrayItemId::RestartClash).label,
            clash_verge_i18n::t!("tray.restartClash")
        );
        assert_eq!(
            entry(&catalogue, TrayItemId::ConfDir).label,
            clash_verge_i18n::t!("tray.confDir")
        );
        assert_eq!(
            entry(&catalogue, TrayItemId::LogsDir).label,
            clash_verge_i18n::t!("tray.logsDir")
        );

        // One of them alone leaves the others to the catalogue.
        let only = build_menu(
            &options("rule", false),
            &IVerge::default(),
            &IProfiles::default(),
            &OwnMenuTexts {
                open_logs: Some("Open Logs".to_owned()),
                ..Default::default()
            },
        );
        assert_eq!(entry(&only, TrayItemId::LogsDir).label, "Open Logs");
        assert_eq!(
            entry(&only, TrayItemId::ConfDir).label,
            clash_verge_i18n::t!("tray.confDir")
        );
    }
}
