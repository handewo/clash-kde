// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The system tray icon, on the StatusNotifierItem API that Plasma's tray uses.
//!
//! The tray host pulls: whenever it needs the icon, the tooltip or the menu, it
//! asks here. So the application hands over a plain [`TraySnapshot`] whenever
//! something changes; nothing holds on to toolkit menu handles.

use crate::{AppIdentity, icons};
use ksni::TrayMethods as _;
use ksni::menu::{CheckmarkItem, RadioGroup, RadioItem, StandardItem, SubMenu};
use std::sync::Arc;
use tokio::sync::Mutex;

/// Which built-in tray icon variant to show when no custom icon is set.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub enum TrayIconVariant {
    #[default]
    Common,
    SysProxy,
    Tun,
}

/// The tray icon: a built-in variant, or custom image bytes (PNG/ICO).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TrayIcon {
    pub variant: TrayIconVariant,
    pub custom: Option<Arc<[u8]>>,
}

/// What is shown beside an entry of the tray menu.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MenuIcon {
    /// An icon of the desktop's icon theme, by name: the tray host looks it up.
    Theme(String),
    /// A picture as PNG data, for what no icon theme has an icon of. The tray
    /// host draws it as it is, so it comes in the colour the menu writes in.
    Picture(Vec<u8>),
}

/// One entry of the tray menu.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MenuItem<Id> {
    pub id: Id,
    pub label: String,
    pub enabled: bool,
    /// `None` for a plain entry; `Some` for a checkmark entry with its state.
    pub checked: Option<bool>,
    /// `Some` for a submenu.
    pub children: Option<Vec<MenuEntry<Id>>>,
    /// What is shown beside the entry; `None` for an entry without a picture.
    pub icon: Option<MenuIcon>,
}

/// One entry of a choice that is shown as radio buttons.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RadioOption<Id> {
    pub id: Id,
    pub label: String,
    /// What is shown beside the entry; `None` for an entry without a picture.
    pub icon: Option<MenuIcon>,
}

/// An entry of the tray menu, or a separator between entries.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MenuEntry<Id> {
    Item(MenuItem<Id>),
    /// The entries of one choice, shown side by side as radio buttons, and
    /// the index of the one that is chosen.
    RadioGroup {
        options: Vec<RadioOption<Id>>,
        selected: usize,
    },
    Separator,
}

/// Everything the tray shows. Replaced as a whole on [`Tray::apply`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TraySnapshot<Id> {
    /// Name of the application, shown by hosts that list items by title.
    pub title: String,
    /// Second line of the tooltip.
    pub tooltip: String,
    /// Optional short label displayed beside the tray icon (`X-Ayatana-Label`,
    /// used for live speed text when enabled).
    pub label: String,
    /// Which icon to show; defaults to the common built-in icon when `None`.
    pub icon: Option<TrayIcon>,
    /// The menu tree shown on right-click (or left-click when `menu_on_activate`).
    pub menu: Vec<MenuEntry<Id>>,
    /// Whether a left click on the icon opens the menu instead of emitting [`TrayEvent::Activate`].
    pub menu_on_activate: bool,
}

impl<Id> Default for TraySnapshot<Id> {
    fn default() -> Self {
        Self {
            title: String::new(),
            tooltip: String::new(),
            label: String::new(),
            icon: None,
            menu: Vec::new(),
            menu_on_activate: false,
        }
    }
}

/// Something the user or tray host did.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TrayEvent<Id> {
    /// A click on the icon itself.
    Activate,
    /// A menu entry was clicked.
    MenuItem(Id),
    /// The host is about to open the menu; the application may refresh it.
    AboutToShow,
}

/// Receives tray events.
///
/// Called on the tray's D-Bus task, so it must return at once: hand any async
/// or GUI work to another task/thread.
pub type Dispatch<Id> = Arc<dyn Fn(TrayEvent<Id>) + Send + Sync>;

/// Why the tray could not be started.
#[derive(Debug, thiserror::Error)]
pub enum TrayError {
    #[error("the session bus is not usable: {0}")]
    Dbus(zbus::Error),
    #[error("the D-Bus call failed: {0}")]
    DBusCall(zbus::fdo::Error),
    #[error("the tray host never took the item")]
    WontShow,
    #[error("the tray service failed: {0:?}")]
    Other(ksni::Error),
}

impl From<ksni::Error> for TrayError {
    fn from(error: ksni::Error) -> Self {
        match error {
            ksni::Error::Dbus(error) => Self::Dbus(error),
            ksni::Error::Watcher(error) => Self::DBusCall(error),
            ksni::Error::WontShow => Self::WontShow,
            // `ksni::Error` is non-exhaustive.
            error => Self::Other(error),
        }
    }
}

enum TrayHandle<Id: Clone + Send + Sync + 'static> {
    Activate(ksni::Handle<TrayImplWith<Id, false>>),
    MenuOnActivate(ksni::Handle<TrayImplWith<Id, true>>),
}

impl<Id: Clone + Send + Sync + 'static> TrayHandle<Id> {
    const fn menu_on_activate(&self) -> bool {
        matches!(self, Self::MenuOnActivate(_))
    }

    async fn spawn(
        identity: AppIdentity,
        snapshot: TraySnapshot<Id>,
        dispatch: Dispatch<Id>,
    ) -> Result<Self, TrayError> {
        let icon_pixmap = resolve_icon_pixmap(snapshot.icon.as_ref());
        if snapshot.menu_on_activate {
            let tray = TrayImplWith::<Id, true> {
                identity,
                snapshot,
                icon_pixmap,
                dispatch,
            };
            Ok(Self::MenuOnActivate(tray.assume_sni_available(true).spawn().await?))
        } else {
            let tray = TrayImplWith::<Id, false> {
                identity,
                snapshot,
                icon_pixmap,
                dispatch,
            };
            Ok(Self::Activate(tray.assume_sni_available(true).spawn().await?))
        }
    }

    async fn replace(&self, snapshot: TraySnapshot<Id>, icon_pixmap: Vec<ksni::Icon>) -> bool {
        match self {
            Self::Activate(handle) => handle
                .update(move |tray| {
                    tray.snapshot = snapshot;
                    tray.icon_pixmap = icon_pixmap;
                })
                .await
                .is_some(),
            Self::MenuOnActivate(handle) => handle
                .update(move |tray| {
                    tray.snapshot = snapshot;
                    tray.icon_pixmap = icon_pixmap;
                })
                .await
                .is_some(),
        }
    }

    async fn update_label(&self, label: String) -> bool {
        match self {
            Self::Activate(handle) => handle
                .update(move |tray| {
                    tray.snapshot.label = label;
                })
                .await
                .is_some(),
            Self::MenuOnActivate(handle) => handle
                .update(move |tray| {
                    tray.snapshot.label = label;
                })
                .await
                .is_some(),
        }
    }

    fn shutdown(&self) -> ksni::ShutdownAwaiter {
        match self {
            Self::Activate(handle) => handle.shutdown(),
            Self::MenuOnActivate(handle) => handle.shutdown(),
        }
    }
}

/// A running tray icon. Dropping it does not remove the icon; [`Tray::shutdown`]
/// does.
pub struct Tray<Id: Clone + Send + Sync + 'static> {
    identity: AppIdentity,
    dispatch: Dispatch<Id>,
    handle: Mutex<Option<TrayHandle<Id>>>,
}

impl<Id: Clone + Send + Sync + 'static> Tray<Id> {
    /// Puts the icon in the tray.
    ///
    /// When no StatusNotifierWatcher is registered (a session without a tray,
    /// or a headless run), this still succeeds: the service keeps waiting for
    /// one to appear.
    pub async fn spawn(
        identity: AppIdentity,
        snapshot: TraySnapshot<Id>,
        dispatch: Dispatch<Id>,
    ) -> Result<Self, TrayError> {
        let handle = TrayHandle::spawn(identity.clone(), snapshot, Arc::clone(&dispatch)).await?;
        Ok(Self {
            identity,
            dispatch,
            handle: Mutex::new(Some(handle)),
        })
    }

    /// Replaces what the tray shows.
    ///
    /// Because ksni binds `MENU_ON_ACTIVATE` at compile time, flipping
    /// `snapshot.menu_on_activate` respawns the StatusNotifierItem seamlessly.
    pub async fn apply(&self, snapshot: TraySnapshot<Id>) -> Result<(), TrayError> {
        let mut guard = self.handle.lock().await;
        let needs_respawn = match guard.as_ref() {
            Some(current) => current.menu_on_activate() != snapshot.menu_on_activate,
            None => true,
        };
        if !needs_respawn && let Some(current) = guard.as_ref() {
            let pixmap = resolve_icon_pixmap(snapshot.icon.as_ref());
            if current.replace(snapshot.clone(), pixmap).await {
                return Ok(());
            }
        }
        if let Some(previous) = guard.take() {
            previous.shutdown().await;
        }
        let fresh = TrayHandle::spawn(self.identity.clone(), snapshot, Arc::clone(&self.dispatch)).await?;
        *guard = Some(fresh);
        drop(guard);
        Ok(())
    }

    /// Updates only the inline tray label (e.g. live transfer speed) without
    /// rebuilding the menu or icon.
    pub async fn update_label(&self, label: String) {
        let guard = self.handle.lock().await;
        if let Some(current) = guard.as_ref() {
            let _ = current.update_label(label).await;
        }
    }

    /// Removes the icon and stops the service.
    pub async fn shutdown(&self) {
        let previous = self.handle.lock().await.take();
        if let Some(previous) = previous {
            previous.shutdown().await;
        }
    }
}

/// The implementation the tray host talks to. One instance per active handle.
struct TrayImplWith<Id: Clone + Send + Sync + 'static, const MENU_ON_ACTIVATE: bool> {
    identity: AppIdentity,
    snapshot: TraySnapshot<Id>,
    icon_pixmap: Vec<ksni::Icon>,
    dispatch: Dispatch<Id>,
}

impl<Id: Clone + Send + Sync + 'static, const MENU_ON_ACTIVATE: bool> ksni::Tray
    for TrayImplWith<Id, MENU_ON_ACTIVATE>
{
    const MENU_ON_ACTIVATE: bool = MENU_ON_ACTIVATE;

    fn id(&self) -> String {
        format!("{}.tray", self.identity.app_id)
    }

    fn title(&self) -> String {
        self.snapshot.title.clone()
    }

    fn icon_pixmap(&self) -> Vec<ksni::Icon> {
        self.icon_pixmap.clone()
    }

    fn tool_tip(&self) -> ksni::ToolTip {
        let description = if self.snapshot.label.is_empty() {
            self.snapshot.tooltip.clone()
        } else if self.snapshot.tooltip.is_empty() {
            self.snapshot.label.clone()
        } else {
            format!("{}\n{}", self.snapshot.tooltip, self.snapshot.label)
        };
        ksni::ToolTip {
            title: self.snapshot.title.clone(),
            description,
            ..Default::default()
        }
    }

    fn x_ayatana_label(&self) -> String {
        self.snapshot.label.clone()
    }

    fn activate(&mut self, _x: i32, _y: i32) {
        (self.dispatch)(TrayEvent::Activate);
    }

    fn menu_about_to_show(&mut self) {
        (self.dispatch)(TrayEvent::AboutToShow);
    }

    fn menu(&self) -> Vec<ksni::MenuItem<Self>> {
        build_menu(&self.snapshot.menu)
    }

    /// Keeps the service alive without a watcher, so the icon appears when a
    /// panel does.
    fn watcher_offline(&self, _reason: ksni::OfflineReason) -> bool {
        true
    }
}

fn build_menu<Id: Clone + Send + Sync + 'static, const MENU_ON_ACTIVATE: bool>(
    entries: &[MenuEntry<Id>],
) -> Vec<ksni::MenuItem<TrayImplWith<Id, MENU_ON_ACTIVATE>>> {
    entries
        .iter()
        .map(|entry| match entry {
            MenuEntry::Separator => ksni::MenuItem::Separator,
            MenuEntry::Item(item) => {
                let (icon_name, icon_data) = icon_parts(item.icon.as_ref());
                if let Some(children) = item.children.as_ref() {
                    SubMenu {
                        label: item.label.clone(),
                        enabled: item.enabled,
                        icon_name,
                        icon_data,
                        submenu: build_menu(children),
                        ..Default::default()
                    }
                    .into()
                } else if let Some(checked) = item.checked {
                    let id = item.id.clone();
                    CheckmarkItem {
                        label: item.label.clone(),
                        enabled: item.enabled,
                        checked,
                        icon_name,
                        icon_data,
                        activate: Box::new(move |tray: &mut TrayImplWith<Id, MENU_ON_ACTIVATE>| {
                            (tray.dispatch)(TrayEvent::MenuItem(id.clone()));
                        }),
                        ..Default::default()
                    }
                    .into()
                } else {
                    let id = item.id.clone();
                    StandardItem {
                        label: item.label.clone(),
                        enabled: item.enabled,
                        icon_name,
                        icon_data,
                        activate: Box::new(move |tray: &mut TrayImplWith<Id, MENU_ON_ACTIVATE>| {
                            (tray.dispatch)(TrayEvent::MenuItem(id.clone()));
                        }),
                        ..Default::default()
                    }
                    .into()
                }
            }
            MenuEntry::RadioGroup { options, selected } => {
                let ids: Vec<Id> = options.iter().map(|option| option.id.clone()).collect();
                RadioGroup {
                    selected: *selected,
                    select: Box::new(move |tray: &mut TrayImplWith<Id, MENU_ON_ACTIVATE>, index: usize| {
                        if let Some(id) = ids.get(index) {
                            (tray.dispatch)(TrayEvent::MenuItem(id.clone()));
                        }
                    }),
                    options: options
                        .iter()
                        .map(|option| {
                            let (icon_name, icon_data) = icon_parts(option.icon.as_ref());
                            RadioItem {
                                label: option.label.clone(),
                                icon_name,
                                icon_data,
                                ..Default::default()
                            }
                        })
                        .collect(),
                }
                .into()
            }
        })
        .collect()
}

/// What the menu of a StatusNotifierItem carries for the picture of an entry:
/// the name of an icon of the theme, and image data. One of the two, never
/// both: a tray host sets the two one after the other, and where it ends with
/// the name, an empty one leaves the entry without a picture (Plasma does).
fn icon_parts(icon: Option<&MenuIcon>) -> (String, Vec<u8>) {
    match icon {
        None => (String::new(), Vec::new()),
        Some(MenuIcon::Theme(name)) => (name.clone(), Vec::new()),
        Some(MenuIcon::Picture(png)) => (String::new(), png.clone()),
    }
}

fn resolve_icon_pixmap(icon: Option<&TrayIcon>) -> Vec<ksni::Icon> {
    if let Some(custom) = icon.and_then(|icon| icon.custom.as_deref())
        && let Some(decoded) = icons::decode_argb32(custom)
    {
        return vec![decoded];
    }
    let built_in = icons::icons();
    match icon.map_or(TrayIconVariant::Common, |icon| icon.variant) {
        TrayIconVariant::Common => built_in.tray.clone(),
        TrayIconVariant::SysProxy => built_in.tray_sysproxy.clone(),
        TrayIconVariant::Tun => built_in.tray_tun.clone(),
    }
}

#[cfg(test)]
mod tests {
    use super::{MenuEntry, MenuIcon, MenuItem, RadioOption, build_menu};

    /// A menu with an entry of every kind that carries a picture, all with the same `icon`.
    fn menu(icon: Option<MenuIcon>) -> Vec<MenuEntry<()>> {
        let entry = |label: &str, checked: Option<bool>, children: Option<Vec<MenuEntry<()>>>| {
            MenuEntry::Item(MenuItem {
                id: (),
                label: label.to_owned(),
                enabled: true,
                checked,
                children,
                icon: icon.clone(),
            })
        };
        vec![
            entry("plain", None, None),
            entry("ticked", Some(true), None),
            entry("submenu", None, Some(Vec::new())),
            MenuEntry::RadioGroup {
                options: vec![RadioOption {
                    id: (),
                    label: "one".to_owned(),
                    icon,
                }],
                selected: 0,
            },
        ]
    }

    /// What the menu carries for the picture of each entry in turn: the icon name and the image data.
    fn carried(menu: &[MenuEntry<()>]) -> Vec<(String, Vec<u8>)> {
        build_menu::<(), false>(menu)
            .iter()
            .map(|entry| match entry {
                ksni::MenuItem::Standard(item) => (item.icon_name.clone(), item.icon_data.clone()),
                ksni::MenuItem::Checkmark(item) => (item.icon_name.clone(), item.icon_data.clone()),
                ksni::MenuItem::SubMenu(item) => (item.icon_name.clone(), item.icon_data.clone()),
                ksni::MenuItem::RadioGroup(group) => {
                    let option = group.options.first().expect("the group has its option");
                    (option.icon_name.clone(), option.icon_data.clone())
                }
                ksni::MenuItem::Separator => (String::new(), Vec::new()),
            })
            .collect()
    }

    /// An icon of the theme goes by its name alone and a picture by its data alone, whichever kind of
    /// entry carries it; an entry without a picture by neither.
    #[test]
    fn an_icon_goes_by_its_name_alone_and_a_picture_by_its_data_alone() {
        let png = vec![137, 80, 78, 71];
        let same = |pair: (String, Vec<u8>)| vec![pair; 4];
        assert_eq!(carried(&menu(None)), same((String::new(), Vec::new())));
        assert_eq!(
            carried(&menu(Some(MenuIcon::Theme("globe".to_owned())))),
            same(("globe".to_owned(), Vec::new()))
        );
        assert_eq!(
            carried(&menu(Some(MenuIcon::Picture(png.clone())))),
            same((String::new(), png))
        );
    }
}
