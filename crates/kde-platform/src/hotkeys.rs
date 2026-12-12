// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Global keyboard shortcuts via KDE Plasma's `org.kde.kglobalaccel` D-Bus
//! daemon, which works natively on both Wayland and X11.

use crate::AppIdentity;
use futures::StreamExt as _;
use std::collections::HashSet;
use std::sync::Arc;
use tokio::sync::Mutex;
use zbus::zvariant::OwnedObjectPath;

/// One global shortcut action to register with KGlobalAccel.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ShortcutSpec {
    pub action_id: String,
    pub label: String,
    /// Human-readable shortcut string like `"Ctrl+Shift+P"`, or empty to leave unbound.
    pub shortcut: String,
}

/// Callback invoked when KGlobalAccel fires a registered shortcut.
pub type ShortcutHandler = Arc<dyn Fn(String) + Send + Sync>;

#[zbus::proxy(
    interface = "org.kde.KGlobalAccel",
    default_service = "org.kde.kglobalaccel",
    default_path = "/kglobalaccel"
)]
trait KGlobalAccel {
    #[zbus(name = "doRegister")]
    fn do_register(&self, action_id: &[&str]) -> zbus::Result<()>;

    #[zbus(name = "setShortcut")]
    fn set_shortcut(&self, action_id: &[&str], keys: &[i32], flags: u32) -> zbus::Result<Vec<i32>>;

    fn unregister(&self, component_unique: &str, shortcut_unique: &str) -> zbus::Result<bool>;

    #[zbus(name = "getComponent")]
    fn get_component(&self, component_unique: &str) -> zbus::Result<OwnedObjectPath>;
}

#[zbus::proxy(
    interface = "org.kde.kglobalaccel.Component",
    default_service = "org.kde.kglobalaccel"
)]
trait KGlobalAccelComponent {
    #[zbus(signal, name = "globalShortcutPressed")]
    fn global_shortcut_pressed(
        &self,
        component_unique: String,
        action_unique: String,
        timestamp: i64,
    ) -> zbus::Result<()>;
}

/// Flags passed to `KGlobalAccel::setShortcut`: `SetPresent (0x2) | NoAutoloading (0x4)`.
const SET_PRESENT_NO_AUTOLOADING: u32 = 0x2 | 0x4;

/// Manages global shortcuts registered with Plasma's `kglobalaccel` service.
pub struct GlobalShortcuts {
    identity: AppIdentity,
    handler: ShortcutHandler,
    state: Mutex<ShortcutState>,
}

#[derive(Default)]
struct ShortcutState {
    registered: HashSet<String>,
    listener: Option<tokio::task::JoinHandle<()>>,
}

impl GlobalShortcuts {
    #[must_use]
    pub fn new(identity: AppIdentity, handler: ShortcutHandler) -> Self {
        Self {
            identity,
            handler,
            state: Mutex::new(ShortcutState::default()),
        }
    }

    /// Synchronizes the registered shortcuts with `org.kde.kglobalaccel`.
    ///
    /// Returns `Ok(())` when `kglobalaccel` is reachable and updated, or an
    /// error if the D-Bus service is unavailable (callers may log and continue
    /// gracefully in headless sessions).
    pub async fn sync(&self, specs: &[ShortcutSpec]) -> zbus::Result<()> {
        let connection = zbus::Connection::session().await?;
        let proxy = KGlobalAccelProxy::new(&connection).await?;

        let component = self.identity.app_id.as_str();
        let friendly_component = self.identity.display_name.as_str();

        let mut guard = self.state.lock().await;
        let mut wanted_ids = HashSet::new();

        for spec in specs {
            let trimmed = spec.shortcut.trim();
            if trimmed.is_empty() {
                continue;
            }
            let Some(qt_key) = parse_qt_shortcut(trimmed) else {
                continue;
            };
            let action_id = [
                component,
                spec.action_id.as_str(),
                friendly_component,
                spec.label.as_str(),
            ];
            proxy.do_register(&action_id).await?;
            let _ = proxy
                .set_shortcut(&action_id, &[qt_key], SET_PRESENT_NO_AUTOLOADING)
                .await?;
            wanted_ids.insert(spec.action_id.clone());
        }

        // Unregister actions that were cleared or removed.
        let stale: Vec<String> = guard.registered.difference(&wanted_ids).cloned().collect();
        for old_id in stale {
            let _ = proxy.unregister(component, &old_id).await;
        }
        guard.registered = wanted_ids;

        // Ensure the signal listener is attached to our component object path.
        if !guard.registered.is_empty()
            && guard.listener.as_ref().is_none_or(tokio::task::JoinHandle::is_finished)
            && let Ok(path) = proxy.get_component(component).await
        {
            let handler = Arc::clone(&self.handler);
            let component_name = component.to_owned();
            let conn = connection.clone();
            let task = tokio::spawn(async move {
                let Ok(builder) = KGlobalAccelComponentProxy::builder(&conn).path(path) else {
                    return;
                };
                let Ok(component_proxy) = builder.build().await else {
                    return;
                };
                let Ok(mut stream) = component_proxy.receive_global_shortcut_pressed().await else {
                    return;
                };
                while let Some(signal) = stream.next().await {
                    if let Ok(args) = signal.args()
                        && args.component_unique == component_name
                    {
                        handler(args.action_unique);
                    }
                }
            });
            guard.listener = Some(task);
        }
        drop(guard);

        Ok(())
    }

    /// Stops listening and unregisters all active shortcuts.
    pub async fn shutdown(&self) {
        let mut guard = self.state.lock().await;
        if let Some(task) = guard.listener.take() {
            task.abort();
        }
        let ids: Vec<String> = guard.registered.drain().collect();
        drop(guard);

        if ids.is_empty() {
            return;
        }
        if let Ok(connection) = zbus::Connection::session().await
            && let Ok(proxy) = KGlobalAccelProxy::new(&connection).await
        {
            for id in ids {
                let _ = proxy.unregister(&self.identity.app_id, &id).await;
            }
        }
    }
}

/// Converts a human-readable shortcut string (e.g. `"Ctrl+Shift+P"`,
/// `"Alt+F2"`, `"Super+Space"`) into a Qt combined key integer (`Qt::Key |
/// Qt::KeyboardModifiers`) as expected by `KGlobalAccel::setShortcut`.
#[must_use]
pub fn parse_qt_shortcut(spec: &str) -> Option<i32> {
    const SHIFT: i32 = 0x0200_0000;
    const CTRL: i32 = 0x0400_0000;
    const ALT: i32 = 0x0800_0000;
    const META: i32 = 0x1000_0000;

    let mut modifiers: i32 = 0;
    let mut key: Option<i32> = None;

    for raw_part in spec.split('+') {
        let token = raw_part.trim();
        if token.is_empty() {
            continue;
        }
        match token.to_ascii_lowercase().as_str() {
            "ctrl" | "control" | "commandorcontrol" | "cmdorctrl" => modifiers |= CTRL,
            "shift" => modifiers |= SHIFT,
            "alt" | "option" => modifiers |= ALT,
            "meta" | "super" | "cmd" | "command" | "win" => modifiers |= META,
            other => {
                key = parse_qt_key(other);
                key?;
            }
        }
    }

    key.map(|code| modifiers | code)
}

fn parse_qt_key(lower: &str) -> Option<i32> {
    if lower.len() == 1 {
        let ch = lower.as_bytes()[0];
        if ch.is_ascii_lowercase() {
            return Some(i32::from(ch.to_ascii_uppercase()));
        }
        if ch.is_ascii_digit()
            || matches!(
                ch,
                b'-' | b'=' | b'[' | b']' | b'\\' | b';' | b'\'' | b',' | b'.' | b'/' | b'`'
            )
        {
            return Some(i32::from(ch));
        }
    }
    if let Some(rest) = lower.strip_prefix('f')
        && let Ok(num) = rest.parse::<i32>()
        && (1..=35).contains(&num)
    {
        // Qt::Key_F1 = 0x01000030
        return Some(0x0100_0030 + (num - 1));
    }
    match lower {
        "escape" | "esc" => Some(0x0100_0000),
        "tab" => Some(0x0100_0001),
        "backspace" => Some(0x0100_0003),
        "return" | "enter" => Some(0x0100_0004),
        "insert" | "ins" => Some(0x0100_0006),
        "delete" | "del" => Some(0x0100_0007),
        "pause" => Some(0x0100_0008),
        "home" => Some(0x0100_0010),
        "end" => Some(0x0100_0011),
        "left" => Some(0x0100_0012),
        "up" => Some(0x0100_0013),
        "right" => Some(0x0100_0014),
        "down" => Some(0x0100_0015),
        "pageup" | "pgup" => Some(0x0100_0016),
        "pagedown" | "pgdown" => Some(0x0100_0017),
        "space" => Some(0x20),
        "plus" => Some(i32::from(b'+')),
        "minus" => Some(i32::from(b'-')),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::parse_qt_shortcut;

    #[test]
    fn parses_standard_shortcuts_to_qt_keycodes() {
        assert_eq!(
            parse_qt_shortcut("Ctrl+Shift+P"),
            Some(0x0400_0000 | 0x0200_0000 | i32::from(b'P'))
        );
        assert_eq!(parse_qt_shortcut("Alt+F1"), Some(0x0800_0000 | 0x0100_0030));
        assert_eq!(parse_qt_shortcut("Meta+Space"), Some(0x1000_0000 | 0x20));
        assert_eq!(
            parse_qt_shortcut("CommandOrControl+1"),
            Some(0x0400_0000 | i32::from(b'1'))
        );
    }

    #[test]
    fn rejects_empty_or_modifier_only_shortcuts() {
        assert_eq!(parse_qt_shortcut(""), None);
        assert_eq!(parse_qt_shortcut("Ctrl+Shift"), None);
        assert_eq!(parse_qt_shortcut("Ctrl+BogusKey"), None);
    }
}
