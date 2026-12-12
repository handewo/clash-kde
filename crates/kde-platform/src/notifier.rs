// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Desktop notifications, on the freedesktop notification API that Plasma
//! implements.

use crate::AppIdentity;
use std::collections::HashMap;
use zbus::zvariant::Value;

/// The part of the notification interface this application uses.
// The allow is for the generated method: its argument list is the D-Bus method's.
#[allow(clippy::too_many_arguments)]
mod proxy {
    use std::collections::HashMap;
    use zbus::zvariant::Value;

    #[zbus::proxy(
        interface = "org.freedesktop.Notifications",
        default_service = "org.freedesktop.Notifications",
        default_path = "/org/freedesktop/Notifications"
    )]
    pub trait Notifications {
        /// Shows a notification and returns the id that replaces or closes it later.
        #[zbus(name = "Notify")]
        fn notify(
            &self,
            app_name: &str,
            replaces_id: u32,
            app_icon: &str,
            summary: &str,
            body: &str,
            actions: &[&str],
            hints: HashMap<&str, Value<'_>>,
            expire_timeout: i32,
        ) -> zbus::Result<u32>;

        fn get_capabilities(&self) -> zbus::Result<Vec<String>>;

        fn close_notification(&self, id: u32) -> zbus::Result<()>;
    }
}

use proxy::NotificationsProxy;

/// Sends notifications.
#[derive(Debug, Clone)]
pub struct Notifier {
    identity: AppIdentity,
    proxy: NotificationsProxy<'static>,
}

/// A notification to show.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Notice {
    /// First line.
    pub summary: String,
    /// Second line; may be empty.
    pub body: String,
}

/// The server's expiry timeout for the notification.
const SERVER_DEFAULT_TIMEOUT: i32 = -1;

impl Notifier {
    /// Connects to the session's notification server.
    pub async fn connect(identity: AppIdentity) -> zbus::Result<Self> {
        let connection = zbus::Connection::session().await?;
        let proxy = NotificationsProxy::new(&connection).await?;
        Ok(Self { identity, proxy })
    }

    /// Shows a notification and returns the id the server gave it.
    pub async fn notify(&self, notice: &Notice) -> zbus::Result<u32> {
        // `desktop-entry` lets the server pick the application's icon and group
        // its notifications, instead of showing a generic one.
        let mut hints: HashMap<&str, Value<'_>> = HashMap::new();
        hints.insert("desktop-entry", Value::from(self.identity.app_id.as_str()));
        self.proxy
            .notify(
                &self.identity.display_name,
                0,
                &self.identity.icon_name,
                &notice.summary,
                &notice.body,
                &[],
                hints,
                SERVER_DEFAULT_TIMEOUT,
            )
            .await
    }
}
