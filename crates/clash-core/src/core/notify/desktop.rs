// Ported from Clash Verge Rev, `src-tauri/src/core/notify/desktop.rs` (GPL-3.0-only).

use std::borrow::Cow;

use crate::{ports::WindowState, runtime::AsyncHandler};
use clash_verge_i18n;

pub enum NotificationEvent<'a> {
    DashboardToggled,
    ClashModeChanged {
        mode: &'a str,
    },
    SystemProxyToggled(bool),
    /// A proxy change failed while no window could report it.
    SystemProxyFailed,
    /// The system proxy guard stopped.
    SystemProxyGuardStopped,
    TunModeToggled(bool),
    LightweightModeEntered,
    ProfilesReactivated,
    AppQuit,
}

/// Whether no app window can currently show the failure.
pub const fn needs_system_notification(state: WindowState) -> bool {
    match state {
        WindowState::Hidden | WindowState::Minimized | WindowState::NotExist => true,
        WindowState::VisibleFocused | WindowState::VisibleUnfocused => false,
    }
}

fn notify(title: Cow<'_, str>, body: Cow<'_, str>) {
    let (title, body) = (title.into_owned(), body.into_owned());
    // Handed to the runtime so that the caller never waits on the desktop.
    AsyncHandler::spawn(move || async move {
        crate::ports::notifier().notify(title, body).await;
    });
}

pub async fn notify_event<'a>(event: NotificationEvent<'a>) {
    match event {
        NotificationEvent::DashboardToggled => {
            let title = clash_verge_i18n::t!("notifications.dashboardToggled.title");
            let body = clash_verge_i18n::t!("notifications.dashboardToggled.body");
            notify(title, body);
        }
        NotificationEvent::ClashModeChanged { mode } => {
            let title = clash_verge_i18n::t!("notifications.clashModeChanged.title");
            let body = clash_verge_i18n::t!("notifications.clashModeChanged.body");
            let body = if body.contains("{mode}") {
                body.replace("{mode}", mode).into()
            } else {
                body
            };
            notify(title, body);
        }
        NotificationEvent::SystemProxyToggled(enabled) => {
            let title = clash_verge_i18n::t!("notifications.systemProxyToggled.title");
            let key = if enabled {
                "notifications.systemProxyToggled.on"
            } else {
                "notifications.systemProxyToggled.off"
            };

            let body = clash_verge_i18n::t!(key);
            notify(title, body);
        }
        NotificationEvent::SystemProxyFailed => {
            let title = clash_verge_i18n::t!("notifications.systemProxyFailed.title");
            let body = clash_verge_i18n::t!("notifications.systemProxyFailed.body");
            notify(title, body);
        }
        NotificationEvent::SystemProxyGuardStopped => {
            let title = clash_verge_i18n::t!("notifications.systemProxyGuardStopped.title");
            let body = clash_verge_i18n::t!("notifications.systemProxyGuardStopped.body");
            notify(title, body);
        }
        NotificationEvent::TunModeToggled(enabled) => {
            let title = clash_verge_i18n::t!("notifications.tunModeToggled.title");
            let key = if enabled {
                "notifications.tunModeToggled.on"
            } else {
                "notifications.tunModeToggled.off"
            };
            let body = clash_verge_i18n::t!(key);
            notify(title, body);
        }
        NotificationEvent::LightweightModeEntered => {
            let title = clash_verge_i18n::t!("notifications.lightweightModeEntered.title");
            let body = clash_verge_i18n::t!("notifications.lightweightModeEntered.body");
            notify(title, body);
        }
        NotificationEvent::ProfilesReactivated => {
            let title = clash_verge_i18n::t!("notifications.profilesReactivated.title");
            let body = clash_verge_i18n::t!("notifications.profilesReactivated.body");
            notify(title, body);
        }
        NotificationEvent::AppQuit => {
            let title = clash_verge_i18n::t!("notifications.appQuit.title");
            let body = clash_verge_i18n::t!("notifications.appQuit.body");
            notify(title, body);
        }
    }
}
