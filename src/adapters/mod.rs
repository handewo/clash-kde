// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Desktop and Qt adapters that implement `clash-core`'s port traits.
//!
//! Nothing here blocks the Qt main thread: backend calls arrive on tokio
//! workers and marshal onto Qt via [`crate::main_thread::queue`].

use crate::bridge::platform;
use crate::main_thread;
use clash_core::api::mihomo::{STREAM_CLOSED_EVENT, STREAM_MESSAGE_EVENT};
use clash_core::ports::{
    self, AppControl, Autostart, BoxFuture, Clipboard, DesktopNotifier, EventSink, HotkeyBinding, HotkeyHost, Ports,
    TrayEntry, TrayHost, TrayIcon, TrayIconKind, TrayItem, TrayItemId, TraySnapshot, WindowHost, WindowOperationResult,
    WindowState,
};
use clash_core::runtime::AsyncHandler;
use kde_platform::hotkeys::{GlobalShortcuts, ShortcutSpec};
use kde_platform::notifier::{Notice, Notifier};
use kde_platform::tray::{
    Dispatch, MenuEntry, MenuItem, RadioOption, Tray, TrayEvent, TrayIcon as PlatformTrayIcon, TrayIconVariant,
    TraySnapshot as PlatformTraySnapshot,
};
use serde_json::Value;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

const QT_REPLY_TIMEOUT: Duration = Duration::from_secs(2);
const MENU_REFRESH_DEBOUNCE: Duration = Duration::from_secs(2);

static TRAY_HOST: OnceLock<Arc<KdeTrayHost>> = OnceLock::new();
static EVENT_SINK: OnceLock<Arc<QtEventSink>> = OnceLock::new();
static HOTKEY_HOST: OnceLock<Arc<KdeHotkeyHost>> = OnceLock::new();

/// Installs all desktop ports into `clash-core`.
///
/// In `smoke` mode autostart and global shortcut writes are suppressed so a
/// headless test can never modify `~/.config/autostart` or Plasma shortcuts.
pub fn install(smoke: bool) {
    let events = Arc::new(QtEventSink::default());
    let _ = EVENT_SINK.set(Arc::clone(&events));

    let tray = Arc::new(KdeTrayHost::new());
    let _ = TRAY_HOST.set(Arc::clone(&tray));

    let hotkeys = Arc::new(KdeHotkeyHost::new(smoke));
    let _ = HOTKEY_HOST.set(Arc::clone(&hotkeys));

    let ports = Ports::new()
        .events(events)
        .window(Arc::new(QtWindowHost))
        .app(Arc::new(QtAppControl))
        .tray(tray)
        .notifier(Arc::new(KdeNotifier::default()))
        .clipboard(Arc::new(QtClipboard))
        .texts(Arc::new(OwnTexts))
        .autostart(Arc::new(XdgAutostart { dry_run: smoke }))
        .hotkeys(hotkeys);

    let _ = ports::install(ports);
}

/// Texts of the application's own for what it shows outside the window, from
/// the translations the window shows.
struct OwnTexts;

impl ports::Texts for OwnTexts {
    fn text(&self, language: &str, key: &str) -> Option<String> {
        // Looked up as the window's `I18n.t` does: part by part into the bundle of the language.
        let bundle: Value =
            serde_json::from_str(crate::i18n::locale_json(crate::i18n::normalize_locale(language))).ok()?;
        let mut at = &bundle;
        for part in key.split('.') {
            at = at.get(part)?;
        }
        at.as_str().filter(|text| !text.is_empty()).map(ToOwned::to_owned)
    }
}

/// Flushes any backend events that were emitted before the `Backend` QML
/// singleton finished initializing.
pub fn flush_pending_events() {
    if let Some(sink) = EVENT_SINK.get() {
        sink.flush_pending();
    }
}

/// Updates the live speed text shown alongside/in the tray icon tooltip.
pub async fn set_tray_speed_label(label: String) {
    if let Some(host) = TRAY_HOST.get() {
        let guard = host.tray.lock().await;
        if let Some(tray) = guard.as_ref() {
            tray.update_label(label).await;
        }
    }
}

/// Removes the tray icon and stops desktop services. Call after `app.exec()`.
pub fn shutdown() {
    AsyncHandler::block_on(async move {
        if let Some(tray) = TRAY_HOST.get() {
            tray.shutdown().await;
        }
        if let Some(hotkeys) = HOTKEY_HOST.get() {
            hotkeys.shutdown().await;
        }
    });
}

// ---------------------------------------------------------------------------
// EventSink
// ---------------------------------------------------------------------------

enum QueuedEvent {
    BackendReady,
    StreamMessage { id: String, payload: String },
    StreamClosed { id: String, reason: String },
    Generic { name: &'static str, payload: String },
}

#[derive(Default)]
struct QtEventSink {
    pending: Mutex<Vec<QueuedEvent>>,
}

impl QtEventSink {
    fn deliver(event: QueuedEvent) -> Result<(), QueuedEvent> {
        // Hold the event in an Option so a failed queue (UI not loaded yet)
        // hands it back for buffering.
        let slot = Arc::new(Mutex::new(Some(event)));
        let moved = Arc::clone(&slot);
        let queued = main_thread::queue(move |mut backend| {
            let Some(event) = moved.lock().unwrap_or_else(|e| e.into_inner()).take() else {
                return;
            };
            match event {
                QueuedEvent::BackendReady => {
                    backend.as_mut().set_ready(true);
                    backend
                        .as_mut()
                        .backend_event("clash://backend-ready".into(), "null".into());
                }
                QueuedEvent::StreamMessage { id, payload } => {
                    backend.as_mut().stream_message(id.into(), payload.into());
                }
                QueuedEvent::StreamClosed { id, reason } => {
                    backend.as_mut().stream_closed(id.into(), reason.into());
                }
                QueuedEvent::Generic { name, payload } => {
                    backend.as_mut().backend_event(name.into(), payload.into());
                }
            }
        });
        if queued {
            Ok(())
        } else {
            match slot.lock().unwrap_or_else(|e| e.into_inner()).take() {
                Some(event) => Err(event),
                None => Ok(()),
            }
        }
    }

    fn flush_pending(&self) {
        let queued = {
            let mut guard = self.pending.lock().unwrap_or_else(|e| e.into_inner());
            std::mem::take(&mut *guard)
        };
        for event in queued {
            let _ = Self::deliver(event);
        }
    }
}

impl EventSink for QtEventSink {
    fn emit(&self, name: &'static str, payload: Value) {
        let event = if name == "clash://backend-ready" {
            QueuedEvent::BackendReady
        } else if name == STREAM_MESSAGE_EVENT {
            let id = payload.get("id").and_then(Value::as_str).unwrap_or_default().to_owned();
            let data = payload.get("data").map_or_else(|| "[]".to_owned(), Value::to_string);
            QueuedEvent::StreamMessage { id, payload: data }
        } else if name == STREAM_CLOSED_EVENT {
            let id = payload.get("id").and_then(Value::as_str).unwrap_or_default().to_owned();
            let reason = payload
                .get("reason")
                .and_then(Value::as_str)
                .unwrap_or_default()
                .to_owned();
            QueuedEvent::StreamClosed { id, reason }
        } else {
            QueuedEvent::Generic {
                name,
                payload: payload.to_string(),
            }
        };

        if let Err(unsent) = Self::deliver(event) {
            self.pending.lock().unwrap_or_else(|e| e.into_inner()).push(unsent);
        }
    }
}

// ---------------------------------------------------------------------------
// WindowHost
// ---------------------------------------------------------------------------

struct QtWindowHost;

fn query_qt<T: Send + 'static>(f: impl FnOnce() -> T + Send + 'static) -> Option<T> {
    let (tx, rx) = std::sync::mpsc::sync_channel(1);
    let queued = main_thread::queue(move |_| {
        let _ = tx.send(f());
    });
    if !queued {
        return None;
    }
    rx.recv_timeout(QT_REPLY_TIMEOUT).ok()
}

fn decode_window_state(code: i32) -> WindowState {
    match code {
        0 => WindowState::VisibleFocused,
        1 => WindowState::VisibleUnfocused,
        2 => WindowState::Minimized,
        3 => WindowState::Hidden,
        _ => WindowState::NotExist,
    }
}

impl WindowHost for QtWindowHost {
    fn state(&self) -> WindowState {
        query_qt(platform::ffi::mainWindowState).map_or(WindowState::NotExist, decode_window_state)
    }

    fn create(&self) -> BoxFuture<bool> {
        Box::pin(async {
            let (tx, rx) = tokio::sync::oneshot::channel();
            let queued = main_thread::queue(move |_| {
                let exists = platform::ffi::mainWindowState() != 4;
                if exists {
                    platform::ffi::showMainWindow(true);
                }
                let _ = tx.send(exists);
            });
            if !queued {
                return false;
            }
            tokio::time::timeout(QT_REPLY_TIMEOUT, rx)
                .await
                .ok()
                .and_then(Result::ok)
                .unwrap_or(false)
        })
    }

    fn activate(&self) -> WindowOperationResult {
        let ok = query_qt(|| {
            if platform::ffi::mainWindowState() == 4 {
                return false;
            }
            platform::ffi::showMainWindow(true);
            true
        })
        .unwrap_or(false);
        if ok {
            WindowOperationResult::Shown
        } else {
            WindowOperationResult::Failed
        }
    }

    fn hide(&self) -> WindowOperationResult {
        let ok = query_qt(|| {
            if platform::ffi::mainWindowState() == 4 {
                return false;
            }
            platform::ffi::hideMainWindow();
            true
        })
        .unwrap_or(false);
        if ok {
            WindowOperationResult::Hidden
        } else {
            WindowOperationResult::Failed
        }
    }

    fn destroy(&self) -> WindowOperationResult {
        // The single Kirigami ApplicationWindow stays alive so the tray can
        // bring it back without reloading the QML engine.
        match self.hide() {
            WindowOperationResult::Hidden => WindowOperationResult::Destroyed,
            other => other,
        }
    }
}

// ---------------------------------------------------------------------------
// AppControl
// ---------------------------------------------------------------------------

struct QtAppControl;

impl AppControl for QtAppControl {
    fn exit(&self, code: i32) {
        // Shut down the tray icon before ending the Qt event loop so Plasma
        // drops the item cleanly instead of waiting for the D-Bus disconnect.
        if let Some(tray) = TRAY_HOST.get() {
            let tray = Arc::clone(tray);
            AsyncHandler::spawn(move || async move {
                tray.shutdown().await;
                let queued = main_thread::queue(move |_| platform::ffi::exitApp(code));
                if !queued {
                    std::process::exit(code);
                }
            });
            return;
        }
        let queued = main_thread::queue(move |_| platform::ffi::exitApp(code));
        if !queued {
            std::process::exit(code);
        }
    }

    fn restart(&self) {
        if let Ok(executable) = std::env::current_exe() {
            let args: Vec<_> = std::env::args_os().skip(1).collect();
            // The new process retries acquiring the singleton lock until this
            // process exits.
            if let Err(error) = std::process::Command::new(&executable).args(&args).spawn() {
                tracing::error!("failed to spawn replacement process {}: {error}", executable.display());
            }
        }
        self.exit(0);
    }
}

// ---------------------------------------------------------------------------
// TrayHost
// ---------------------------------------------------------------------------

struct KdeTrayHost {
    tray: tokio::sync::Mutex<Option<Tray<TrayItemId>>>,
    available_marked: AtomicBool,
    last_about_to_show: Mutex<Option<Instant>>,
}

impl KdeTrayHost {
    fn new() -> Self {
        Self {
            tray: tokio::sync::Mutex::new(None),
            available_marked: AtomicBool::new(false),
            last_about_to_show: Mutex::new(None),
        }
    }

    fn mark_available(&self) {
        if !self.available_marked.swap(true, Ordering::AcqRel) {
            let _ = main_thread::queue(|mut backend| {
                backend.as_mut().set_tray_available(true);
                platform::ffi::setQuitOnLastWindowClosed(false);
            });
        }
    }

    fn handle_event(&self, event: TrayEvent<TrayItemId>) {
        match event {
            TrayEvent::Activate => clash_core::tray::Tray::global().on_activate(),
            TrayEvent::MenuItem(id) => clash_core::tray::Tray::global().on_menu_event(id),
            TrayEvent::AboutToShow => {
                let should_refresh = {
                    let mut guard = self.last_about_to_show.lock().unwrap_or_else(|e| e.into_inner());
                    let now = Instant::now();
                    if guard.is_none_or(|prev| now.duration_since(prev) >= MENU_REFRESH_DEBOUNCE) {
                        *guard = Some(now);
                        true
                    } else {
                        false
                    }
                };
                if should_refresh {
                    AsyncHandler::spawn(|| async {
                        let _ = clash_core::tray::Tray::global().update_menu().await;
                    });
                }
            }
        }
    }

    async fn shutdown(&self) {
        let tray = self.tray.lock().await.take();
        if let Some(tray) = tray {
            tray.shutdown().await;
        }
    }
}

impl TrayHost for KdeTrayHost {
    fn set_snapshot(&self, snapshot: Arc<TraySnapshot>) -> BoxFuture<anyhow::Result<()>> {
        let mapped = map_snapshot(&snapshot);
        Box::pin(async move {
            let Some(host) = TRAY_HOST.get() else {
                anyhow::bail!("tray host is not installed");
            };
            let mut guard = host.tray.lock().await;
            if let Some(tray) = guard.as_ref() {
                tray.apply(mapped).await?;
            } else {
                let host_for_dispatch = Arc::clone(host);
                let dispatch: Dispatch<TrayItemId> = Arc::new(move |event| {
                    host_for_dispatch.handle_event(event);
                });
                let tray = Tray::spawn(crate::identity(), mapped, dispatch).await?;
                *guard = Some(tray);
                host.mark_available();
            }
            Ok(())
        })
    }
}

fn map_snapshot(snapshot: &TraySnapshot) -> PlatformTraySnapshot<TrayItemId> {
    PlatformTraySnapshot {
        title: snapshot.title.clone(),
        tooltip: snapshot.tooltip.clone(),
        label: String::new(),
        icon: snapshot.icon.as_ref().map(map_icon),
        menu: snapshot.menu.iter().map(map_entry).collect(),
        menu_on_activate: snapshot.menu_on_activate,
    }
}

fn map_icon(icon: &TrayIcon) -> PlatformTrayIcon {
    PlatformTrayIcon {
        variant: match icon.kind {
            TrayIconKind::Common => TrayIconVariant::Common,
            TrayIconKind::SysProxy => TrayIconVariant::SysProxy,
            TrayIconKind::Tun => TrayIconVariant::Tun,
        },
        custom: icon.custom.clone(),
    }
}

fn map_entry(entry: &TrayEntry) -> MenuEntry<TrayItemId> {
    match entry {
        TrayEntry::Separator => MenuEntry::Separator,
        TrayEntry::Item(TrayItem {
            id,
            label,
            enabled,
            checked,
            children,
            icon,
        }) => MenuEntry::Item(MenuItem {
            id: id.clone(),
            label: label.clone(),
            enabled: *enabled,
            checked: *checked,
            children: children.as_ref().map(|items| items.iter().map(map_entry).collect()),
            icon: icon.clone(),
        }),
        TrayEntry::RadioGroup(items) => MenuEntry::RadioGroup {
            options: items
                .iter()
                .map(|item| RadioOption {
                    id: item.id.clone(),
                    label: item.label.clone(),
                    icon: item.icon.clone(),
                })
                .collect(),
            // With none chosen no index matches, so none is switched on.
            selected: items
                .iter()
                .position(|item| item.checked == Some(true))
                .unwrap_or(usize::MAX),
        },
    }
}

// ---------------------------------------------------------------------------
// DesktopNotifier
// ---------------------------------------------------------------------------

#[derive(Default)]
struct KdeNotifier {
    notifier: Arc<tokio::sync::Mutex<Option<Notifier>>>,
}

impl DesktopNotifier for KdeNotifier {
    fn notify(&self, title: String, body: String) -> BoxFuture<()> {
        let notice = Notice { summary: title, body };
        let cache = Arc::clone(&self.notifier);
        // Lazy-connect once and reuse; never fail callers if no server is active.
        Box::pin(async move {
            let mut guard = cache.lock().await;
            if guard.is_none() {
                match Notifier::connect(crate::identity()).await {
                    Ok(notifier) => *guard = Some(notifier),
                    Err(error) => {
                        tracing::warn!("could not connect to notification server: {error}");
                        return;
                    }
                }
            }
            if let Some(notifier) = guard.as_ref()
                && let Err(error) = notifier.notify(&notice).await
            {
                tracing::warn!("desktop notification failed: {error}");
            }
        })
    }
}

// ---------------------------------------------------------------------------
// Clipboard
// ---------------------------------------------------------------------------

struct QtClipboard;

impl Clipboard for QtClipboard {
    fn set_text(&self, text: String) -> anyhow::Result<()> {
        let copied = query_qt(move || {
            platform::ffi::setClipboardText(&text);
            true
        })
        .unwrap_or(false);
        if copied {
            Ok(())
        } else {
            anyhow::bail!("Qt GUI thread is unavailable for clipboard write")
        }
    }
}

// ---------------------------------------------------------------------------
// Autostart
// ---------------------------------------------------------------------------

struct XdgAutostart {
    dry_run: bool,
}

impl Autostart for XdgAutostart {
    fn set_enabled(&self, enabled: bool) -> anyhow::Result<()> {
        if self.dry_run {
            return Ok(());
        }
        kde_platform::autostart::set_enabled(&crate::identity(), enabled)?;
        Ok(())
    }
}

// ---------------------------------------------------------------------------
// HotkeyHost (org.kde.kglobalaccel)
// ---------------------------------------------------------------------------

struct KdeHotkeyHost {
    dry_run: bool,
    shortcuts: Arc<GlobalShortcuts>,
}

impl KdeHotkeyHost {
    fn new(dry_run: bool) -> Self {
        let shortcuts = Arc::new(GlobalShortcuts::new(
            crate::identity(),
            Arc::new(|action_id: String| {
                clash_core::hotkey::Hotkey::global().trigger(&action_id);
            }),
        ));
        Self { dry_run, shortcuts }
    }

    async fn shutdown(&self) {
        if !self.dry_run {
            self.shortcuts.shutdown().await;
        }
    }
}

impl HotkeyHost for KdeHotkeyHost {
    fn sync(&self, bindings: Vec<HotkeyBinding>) -> BoxFuture<anyhow::Result<()>> {
        if self.dry_run {
            return Box::pin(async { Ok(()) });
        }
        let shortcuts = Arc::clone(&self.shortcuts);
        let specs: Vec<ShortcutSpec> = bindings
            .into_iter()
            .map(|b| ShortcutSpec {
                action_id: b.action_id,
                label: b.label,
                shortcut: b.shortcut,
            })
            .collect();
        Box::pin(async move {
            shortcuts.sync(&specs).await?;
            Ok(())
        })
    }
}

#[cfg(test)]
mod tests {
    use super::OwnTexts;
    use clash_core::ports::Texts;
    use clash_core::tray::{OWN_OPEN_CONFIGURATION, OWN_OPEN_LOGS, OWN_RESTART_CORE};

    /// What the tray calls restarting the core and the two folders is the application's own
    /// text, as the user named them on 2026-12-27: there in every language the interface has,
    /// and naming no product.
    #[test]
    fn restarting_the_core_and_the_two_folders_are_the_application_s_own_texts_in_every_language() {
        let texts = OwnTexts;
        for (code, _) in crate::i18n::LANGUAGES {
            for key in [OWN_RESTART_CORE, OWN_OPEN_CONFIGURATION, OWN_OPEN_LOGS] {
                let text = texts.text(code, key).unwrap_or_default();
                assert!(!text.is_empty() && !text.contains("Clash"), "{code} {key}: {text}");
            }
        }
        assert_eq!(texts.text("en", OWN_RESTART_CORE).as_deref(), Some("Restart Core"));
        assert_eq!(texts.text("zh-TW", OWN_RESTART_CORE).as_deref(), Some("重新啟動內核"));
        assert_eq!(
            texts.text("en", OWN_OPEN_CONFIGURATION).as_deref(),
            Some("Open Configuration")
        );
        assert_eq!(texts.text("en", OWN_OPEN_LOGS).as_deref(), Some("Open Logs"));
        // Following the system gives the system's language; a key there is no text under gives none.
        assert!(texts.text("auto", OWN_RESTART_CORE).is_some());
        assert!(texts.text("en", "kde.settings.noSuchKey").is_none());
    }
}
