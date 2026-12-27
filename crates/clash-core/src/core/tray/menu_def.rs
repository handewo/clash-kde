// Ported from Clash Verge Rev, `src-tauri/src/core/tray/menu_def.rs` (GPL-3.0-only).

use clash_verge_i18n::t;
use std::borrow::Cow;

/// The texts of the tray menu, in the user's language.
///
/// Upstream defined a string id next to each text, which it then parsed to
/// find out what was clicked. The entries are identified by
/// [`TrayItemId`](crate::ports::TrayItemId) here instead, so there is nothing
/// left to define here but the texts.
macro_rules! define_menu {
    ($($field:ident, $text:expr),+ $(,)?) => {
        #[derive(Debug)]
        pub struct MenuTexts {
            $(pub $field: Cow<'static, str>),+
        }

        impl MenuTexts {
            pub fn new() -> Self {
                Self {
                    $($field: t!($text),)+
                }
            }
        }
    };
}

/// Texts of the application's own for entries of the menu, each a key of its
/// own translations: what its Settings call restarting the core, where the
/// catalogue of Clash Verge Rev names the core "Clash" ("Restart Clash Core",
/// "重启 Clash 内核"); and "Open Configuration" and "Open Logs" for the two
/// folders, where the catalogue names them by what they hold ("Configuration
/// Directory", "Log Directory").
pub const OWN_RESTART_CORE: &str = "kde.settings.restartCore";
pub const OWN_OPEN_CONFIGURATION: &str = "kde.tray.openConfiguration";
pub const OWN_OPEN_LOGS: &str = "kde.tray.openLogs";

define_menu! {
    dashboard, "tray.dashboard",
    rule_mode, "tray.ruleMode",
    global_mode, "tray.globalMode",
    direct_mode, "tray.directMode",
    profiles, "tray.profiles",
    system_proxy, "tray.systemProxy",
    tun_mode, "tray.tunMode",
    conf_dir, "tray.confDir",
    logs_dir, "tray.logsDir",
    restart_clash, "tray.restartClash",
    restart_app, "tray.restartApp",
    exit, "tray.exit",
}

/// The icon beside each entry of the tray menu, by its name in the desktop's
/// icon theme.
///
/// Where the interface has an icon for the same thing, the tray has it too:
/// the sidebar's Profiles, Settings' Restart Core, its two folders and Quit,
/// and the Proxies page's pairing of a direct connection with a wired port
/// and of proxied traffic with a globe. The log directory has the
/// configuration directory's open folder: both open a folder, and they are
/// told apart by their names. Rule Mode has the theme's line that forks, the
/// figure the application's Rules icon draws; TUN Mode has the theme's VPN, a
/// tunnel the whole system goes through; Restart Application has the theme's
/// refresh, Restart Clash Core its restart. A profile in the Profiles submenu
/// has none: told apart by their names, a page beside each of them would say
/// the same of all.
///
/// The names are ones Breeze draws at 16 px and at 22 px, the sizes a menu
/// draws its icons in, with one exception: the proxy's is the icon KDE's own
/// settings use, which Breeze draws at 22 px only.
#[derive(Debug)]
pub struct MenuIcons {
    pub dashboard: &'static str,
    pub rule_mode: &'static str,
    pub global_mode: &'static str,
    pub direct_mode: &'static str,
    pub profiles: &'static str,
    pub system_proxy: &'static str,
    pub tun_mode: &'static str,
    pub restart_clash: &'static str,
    pub restart_app: &'static str,
    pub conf_dir: &'static str,
    pub logs_dir: &'static str,
    pub exit: &'static str,
}

impl MenuIcons {
    pub const fn new() -> Self {
        Self {
            dashboard: "window",
            rule_mode: "fork",
            global_mode: "globe",
            direct_mode: "network-wired",
            profiles: "document-multiple",
            system_proxy: "preferences-system-network-proxy",
            tun_mode: "network-vpn",
            restart_clash: "system-reboot",
            restart_app: "view-refresh",
            conf_dir: "folder-open",
            logs_dir: "folder-open",
            exit: "application-exit",
        }
    }
}

/// What a click on the tray icon itself does, as configured.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum TrayAction {
    SystemProxy,
    TunMode,
    MainWindow,
    TrayMenu,
    Unknown,
}

impl From<&str> for TrayAction {
    fn from(s: &str) -> Self {
        match s {
            "system_proxy" => Self::SystemProxy,
            "tun_mode" => Self::TunMode,
            "main_window" => Self::MainWindow,
            "tray_menu" => Self::TrayMenu,
            _ => Self::Unknown,
        }
    }
}
