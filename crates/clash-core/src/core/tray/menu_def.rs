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
