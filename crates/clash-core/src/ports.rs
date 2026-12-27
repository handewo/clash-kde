// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The traits through which the backend touches the desktop.
//!
//! The backend has no Qt and no toolkit of its own: whatever shows something,
//! ends the process or reaches outside of it goes through a port. The
//! application installs one implementation of each before any backend code
//! runs ([`install`]). A port that was not installed does nothing and reports
//! failure, so the backend can be tested without a desktop.
//!
//! Ports are called from any thread. An implementation must not block the
//! caller's thread on the GUI: hand the work over and return.

use std::future::Future;
use std::pin::Pin;
use std::sync::{Arc, OnceLock};

/// A future that can be handed to another thread.
pub type BoxFuture<T> = Pin<Box<dyn Future<Output = T> + Send>>;

/// Where the backend sends what the UI should know.
pub trait EventSink: Send + Sync + 'static {
    /// Delivers an event to the UI.
    ///
    /// `name` is one of the contract's event names and `payload` its JSON
    /// value. Called from backend threads; must not block.
    fn emit(&self, name: &'static str, payload: serde_json::Value);
}

/// What the user can see of the main window.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WindowState {
    VisibleFocused,
    VisibleUnfocused,
    Minimized,
    Hidden,
    NotExist,
}

/// How a request about the window ended.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WindowOperationResult {
    Shown,
    Hidden,
    Created,
    Destroyed,
    Failed,
    NoAction,
}

/// The main window, as far as the backend is concerned.
pub trait WindowHost: Send + Sync + 'static {
    fn state(&self) -> WindowState;

    /// Creates the window, kept hidden until its content is ready. True once
    /// the window exists.
    fn create(&self) -> BoxFuture<bool>;

    /// Un-minimises, shows and gives focus to the window.
    fn activate(&self) -> WindowOperationResult;

    /// Hides the window without destroying it.
    fn hide(&self) -> WindowOperationResult;

    /// Destroys the window, to free what the UI holds.
    fn destroy(&self) -> WindowOperationResult;
}

/// Ending or restarting the process.
pub trait AppControl: Send + Sync + 'static {
    /// Ends the process with `code`, after whatever cleanup is already done.
    fn exit(&self, code: i32);

    /// Starts the process again in place of this one.
    fn restart(&self);
}

/// Desktop notifications, outside of the window.
pub trait DesktopNotifier: Send + Sync + 'static {
    /// Shows a notification; the future ends once it was handed over.
    fn notify(&self, title: String, body: String) -> BoxFuture<()>;
}

/// The system clipboard.
pub trait Clipboard: Send + Sync + 'static {
    fn set_text(&self, text: String) -> anyhow::Result<()>;
}

/// Texts of the application's own for what the backend shows outside the window.
pub trait Texts: Send + Sync + 'static {
    /// The text under `key`, a key of the application's own translations, in
    /// the language its setting names (`language`; "auto" follows the system);
    /// `None` where there is none.
    fn text(&self, language: &str, key: &str) -> Option<String>;
}

/// Starting with the session.
pub trait Autostart: Send + Sync + 'static {
    fn set_enabled(&self, enabled: bool) -> anyhow::Result<()>;
}

/// One global shortcut entry handed to [`HotkeyHost`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HotkeyBinding {
    pub action_id: String,
    pub label: String,
    pub shortcut: String,
}

/// Global keyboard shortcuts (implemented via `org.kde.kglobalaccel` on Plasma).
pub trait HotkeyHost: Send + Sync + 'static {
    fn sync(&self, bindings: Vec<HotkeyBinding>) -> BoxFuture<anyhow::Result<()>>;
}

/// Which of the application's icons the tray shows.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TrayIconKind {
    /// Neither the system proxy nor TUN is on.
    Common,
    /// The system proxy is on.
    SysProxy,
    /// TUN mode is on.
    Tun,
}

/// The tray icon: one of the application's, or the user's own file for that state.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrayIcon {
    pub kind: TrayIconKind,
    /// The bytes of the icon file the user chose for that state, if there is one.
    pub custom: Option<Arc<[u8]>>,
}

/// What a tray menu entry does.
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum TrayItemId {
    /// Show, or hide, the window.
    Dashboard,
    RuleMode,
    GlobalMode,
    DirectMode,
    SystemProxy,
    TunMode,
    /// Open the configuration directory.
    ConfDir,
    /// Open the log directory.
    LogsDir,
    /// Restart the core.
    RestartClash,
    /// Restart the application.
    RestartApp,
    Exit,
    /// Make the profile with this uid the active one.
    Profile(String),
    /// The profiles submenu. An entry that only holds others; it is never reported back.
    Profiles,
}

/// One entry of the tray menu.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrayItem {
    pub id: TrayItemId,
    pub label: String,
    pub enabled: bool,
    /// `None` for a plain entry; `Some` for one that can be ticked, with its state.
    pub checked: Option<bool>,
    /// `Some` for a submenu.
    pub children: Option<Vec<TrayEntry>>,
    /// The picture beside the entry; `None` for an entry without one.
    pub icon: Option<TrayEntryIcon>,
}

/// The picture beside an entry of the tray menu.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TrayEntryIcon {
    /// An icon of the desktop's icon theme, by name: the tray host looks it up.
    Theme(&'static str),
    /// A drawing of the application's own, by name. No icon theme has it, so
    /// the application hands it to the tray as pixels, drawn in the colour of
    /// the menu's text; where it cannot be drawn the entry has no picture.
    Own(&'static str),
}

/// An entry of the tray menu, or a line between entries.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TrayEntry {
    Item(TrayItem),
    /// Entries of which exactly one is chosen, shown side by side as radio
    /// buttons: the tray host marks the one whose `checked` is `Some(true)`
    /// and none can be switched off by itself. Each keeps its own `id`.
    RadioGroup(Vec<TrayItem>),
    Separator,
}

/// Everything the tray shows. It is replaced as a whole.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct TraySnapshot {
    /// The application's name, as tray hosts list it.
    pub title: String,
    /// The second line of the tooltip.
    pub tooltip: String,
    pub icon: Option<TrayIcon>,
    pub menu: Vec<TrayEntry>,
    /// A click on the icon opens the menu instead of reaching the backend.
    pub menu_on_activate: bool,
}

/// The system tray icon.
pub trait TrayHost: Send + Sync + 'static {
    /// Shows `snapshot`, creating the tray icon if there is none yet.
    fn set_snapshot(&self, snapshot: Arc<TraySnapshot>) -> BoxFuture<anyhow::Result<()>>;
}

/// The installed ports. Build one with [`Ports::new`] and hand it to
/// [`install`].
#[derive(Default)]
pub struct Ports {
    tray: Option<Arc<dyn TrayHost>>,
    events: Option<Arc<dyn EventSink>>,
    window: Option<Arc<dyn WindowHost>>,
    app: Option<Arc<dyn AppControl>>,
    notifier: Option<Arc<dyn DesktopNotifier>>,
    clipboard: Option<Arc<dyn Clipboard>>,
    texts: Option<Arc<dyn Texts>>,
    autostart: Option<Arc<dyn Autostart>>,
    hotkeys: Option<Arc<dyn HotkeyHost>>,
}

impl Ports {
    #[must_use]
    pub const fn new() -> Self {
        Self {
            tray: None,
            events: None,
            window: None,
            app: None,
            notifier: None,
            clipboard: None,
            texts: None,
            autostart: None,
            hotkeys: None,
        }
    }

    #[must_use]
    pub fn tray(mut self, host: Arc<dyn TrayHost>) -> Self {
        self.tray = Some(host);
        self
    }

    #[must_use]
    pub fn events(mut self, sink: Arc<dyn EventSink>) -> Self {
        self.events = Some(sink);
        self
    }

    #[must_use]
    pub fn window(mut self, host: Arc<dyn WindowHost>) -> Self {
        self.window = Some(host);
        self
    }

    #[must_use]
    pub fn app(mut self, control: Arc<dyn AppControl>) -> Self {
        self.app = Some(control);
        self
    }

    #[must_use]
    pub fn notifier(mut self, notifier: Arc<dyn DesktopNotifier>) -> Self {
        self.notifier = Some(notifier);
        self
    }

    #[must_use]
    pub fn clipboard(mut self, clipboard: Arc<dyn Clipboard>) -> Self {
        self.clipboard = Some(clipboard);
        self
    }

    #[must_use]
    pub fn texts(mut self, texts: Arc<dyn Texts>) -> Self {
        self.texts = Some(texts);
        self
    }

    #[must_use]
    pub fn autostart(mut self, autostart: Arc<dyn Autostart>) -> Self {
        self.autostart = Some(autostart);
        self
    }

    #[must_use]
    pub fn hotkeys(mut self, hotkeys: Arc<dyn HotkeyHost>) -> Self {
        self.hotkeys = Some(hotkeys);
        self
    }
}

static PORTS: OnceLock<Ports> = OnceLock::new();

/// Installs the ports. `Err` carries them back if some were already installed.
pub fn install(ports: Ports) -> Result<(), Box<Ports>> {
    PORTS.set(ports).map_err(Box::new)
}

struct NoopTray;
struct NoopEvents;
struct NoopWindow;
struct NoopApp;
struct NoopNotifier;
struct NoopClipboard;
struct NoopTexts;
struct NoopAutostart;
struct NoopHotkeys;

impl TrayHost for NoopTray {
    fn set_snapshot(&self, _snapshot: Arc<TraySnapshot>) -> BoxFuture<anyhow::Result<()>> {
        Box::pin(async { Err(not_installed("tray")) })
    }
}

impl EventSink for NoopEvents {
    fn emit(&self, _name: &'static str, _payload: serde_json::Value) {}
}

impl WindowHost for NoopWindow {
    fn state(&self) -> WindowState {
        WindowState::NotExist
    }

    fn create(&self) -> BoxFuture<bool> {
        Box::pin(async { false })
    }

    fn activate(&self) -> WindowOperationResult {
        WindowOperationResult::Failed
    }

    fn hide(&self) -> WindowOperationResult {
        WindowOperationResult::Failed
    }

    fn destroy(&self) -> WindowOperationResult {
        WindowOperationResult::Failed
    }
}

impl AppControl for NoopApp {
    fn exit(&self, _code: i32) {}

    fn restart(&self) {}
}

impl DesktopNotifier for NoopNotifier {
    fn notify(&self, _title: String, _body: String) -> BoxFuture<()> {
        Box::pin(async {})
    }
}

impl Clipboard for NoopClipboard {
    fn set_text(&self, _text: String) -> anyhow::Result<()> {
        Err(not_installed("clipboard"))
    }
}

impl Texts for NoopTexts {
    fn text(&self, _language: &str, _key: &str) -> Option<String> {
        None
    }
}

impl Autostart for NoopAutostart {
    fn set_enabled(&self, _enabled: bool) -> anyhow::Result<()> {
        Err(not_installed("autostart"))
    }
}

impl HotkeyHost for NoopHotkeys {
    fn sync(&self, _bindings: Vec<HotkeyBinding>) -> BoxFuture<anyhow::Result<()>> {
        Box::pin(async { Ok(()) })
    }
}

fn not_installed(port: &str) -> anyhow::Error {
    anyhow::anyhow!("no {port} port was installed")
}

/// Defines `name()`, which returns the installed port or a stand-in that does
/// nothing.
macro_rules! port {
    ($name:ident, $field:ident, $trait:path, $noop:ident) => {
        pub fn $name() -> &'static dyn $trait {
            static NOOP: $noop = $noop;
            PORTS
                .get()
                .and_then(|ports| ports.$field.as_deref())
                .unwrap_or(&NOOP)
        }
    };
}

port!(tray, tray, TrayHost, NoopTray);
port!(events, events, EventSink, NoopEvents);
port!(window, window, WindowHost, NoopWindow);
port!(app, app, AppControl, NoopApp);
port!(notifier, notifier, DesktopNotifier, NoopNotifier);
port!(texts, texts, Texts, NoopTexts);
port!(clipboard, clipboard, Clipboard, NoopClipboard);
port!(autostart, autostart, Autostart, NoopAutostart);
port!(hotkeys, hotkeys, HotkeyHost, NoopHotkeys);
