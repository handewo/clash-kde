// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The order in which the backend comes up.
//!
//! Ported from Clash Verge Rev's `src-tauri/src/utils/resolve/mod.rs` and the
//! start of its `lib.rs`. The steps are upstream's; what is gone is the webview
//! (its window, its theme watcher), the deep-link registration, the
//! self-updater, the hotkeys and the lightweight mode.
//!
//! The application calls, in this order:
//!
//! 1. [`check_singleton`], then [`prepare`] — before any toolkit exists;
//! 2. installs the ports, and calls [`spawn_resolve`], [`setup_sync`] and
//!    [`init_signal`].
//!
//! [`spawn_resolve`] creates the window through the `window` port once the
//! configuration says whether it should start silently.

use crate::config::Config;
use crate::core::CoreManager;
use crate::core::Timer;
use crate::core::handle::Handle;
use crate::core::manager::CoreFailure;
use crate::core::notification::FrontendEvent;
use crate::core::notify::NoticeStatus;
use crate::core::service::{SERVICE_MANAGER, ServiceManager};
use crate::core::{auto_backup, logger, tray::Tray};
use crate::feat;
use crate::runtime::AsyncHandler;
use crate::utils::server::SingletonDisposition;
use crate::utils::{init, server, window_manager::WindowManager};
use crate::{Type, logging, logging_error};
use anyhow::Result;
use std::sync::atomic::{AtomicBool, Ordering};

static RESOLVE_DONE: AtomicBool = AtomicBool::new(false);

/// The UI language saved in `verge.yaml`, read before anything else starts.
///
/// The application aligns its process locale to it (fonts, the toolkit's own
/// strings), which has to happen before the toolkit initialises — long before
/// the configuration is loaded properly.
pub fn configured_language() -> Option<String> {
    let text = std::fs::read_to_string(crate::utils::dirs::verge_path().ok()?).ok()?;
    language_from_verge_yaml(&text)
}

/// The theme mode saved in `verge.yaml` (`light`, `dark` or `system`), read
/// before anything else starts. The theme is applied before the window
/// exists, so that the window never comes up in the session's colours and
/// then switches.
pub fn configured_theme_mode() -> Option<String> {
    let text = std::fs::read_to_string(crate::utils::dirs::verge_path().ok()?).ok()?;
    theme_mode_from_verge_yaml(&text)
}

fn theme_mode_from_verge_yaml(text: &str) -> Option<String> {
    #[derive(serde::Deserialize)]
    struct ThemeMode {
        theme_mode: Option<String>,
    }
    let saved: ThemeMode = serde_yaml_ng::from_str(text).ok()?;
    saved
        .theme_mode
        .map(|mode| mode.trim().to_owned())
        .filter(|mode| !mode.is_empty())
}

fn language_from_verge_yaml(text: &str) -> Option<String> {
    #[derive(serde::Deserialize)]
    struct Language {
        language: Option<String>,
    }
    let saved: Language = serde_yaml_ng::from_str(text).ok()?;
    saved
        .language
        .map(|language| language.trim().to_owned())
        .filter(|language| !language.is_empty())
}

/// Makes sure this is the only instance.
///
/// `Secondary` means another instance is running: it has been asked to show
/// its window, and this process has nothing left to do.
pub async fn check_singleton() -> Result<SingletonDisposition> {
    check_singleton_with_deep_link(None).await
}

/// Like [`check_singleton`], forwarding `deep_link` to the existing primary
/// instance when one is already running.
pub async fn check_singleton_with_deep_link(deep_link: Option<&str>) -> Result<SingletonDisposition> {
    logging!(debug, Type::Setup, "开始检查单例实例...");
    server::check_singleton_with_deep_link(deep_link).await
}

/// What to do after looking for another instance.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StartupAction {
    Continue,
    ExitSuccess,
    ExitFailure,
}

/// Decides from the result of [`check_singleton`], reporting a failure on the way.
pub fn handle_singleton_startup(
    result: Result<SingletonDisposition>,
    report_error: impl FnOnce(&anyhow::Error),
) -> StartupAction {
    match result {
        Ok(SingletonDisposition::Primary) => StartupAction::Continue,
        Ok(SingletonDisposition::Secondary) => StartupAction::ExitSuccess,
        Err(error) => {
            report_error(&error);
            StartupAction::ExitFailure
        }
    }
}

/// Creates the application's directories and files, installs the shared mihomo
/// client (unless the caller already installed one, e.g. a mock), and starts
/// logging.
///
/// Blocks until done: nothing may log before it, so it runs before the
/// toolkit and its threads exist.
pub fn prepare() -> Result<()> {
    AsyncHandler::block_on(async {
        logging_error!(Type::Setup, init::init_config().await);
        logging!(info, Type::Setup, "Initializing logger");
        logger::init().await?;
        init_mihomo_client()
    })
}

fn init_mihomo_client() -> Result<()> {
    if mihomo_client::global().is_some() {
        return Ok(());
    }
    let socket_path = crate::config::IClashTemp::guard_external_controller_ipc();
    let client = mihomo_client::MihomoContext::build_client(&mihomo_client::Protocol::LocalSocket, Some(&socket_path))?;
    let context = mihomo_client::MihomoContext::new(
        mihomo_client::Protocol::LocalSocket,
        None,
        None,
        None,
        Some(socket_path),
        mihomo_client::DEFAULT_REQUEST_TIMEOUT,
        client,
    );
    let _ = mihomo_client::install_global(mihomo_client::Mihomo::new(context));
    Ok(())
}

/// Controls which background subsystems [`spawn_resolve_with`] brings up.
///
/// Production runs use [`Default::default`] (everything enabled); headless
/// smoke runs disable the real core while exercising the rest of the backend.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ResolveOptions {
    pub start_core: bool,
    pub start_tray: bool,
    /// When true, skips spawning `verge-mihomo` and marks the core running
    /// against an already-installed mock [`mihomo_client::Mihomo`].
    pub mock_running: bool,
    /// Optional `clash://` / `clash-verge://` URI passed on initial launch.
    pub deep_link: Option<String>,
}

impl Default for ResolveOptions {
    fn default() -> Self {
        Self {
            start_core: true,
            start_tray: true,
            mock_running: false,
            deep_link: None,
        }
    }
}

/// Starts the embedded HTTP server (which also holds the single-instance lock)
/// and marks its `/commands/visible` endpoint ready for secondary instances.
pub fn setup_sync() {
    server::set_commands_ready();
    AsyncHandler::spawn(|| async {
        AsyncHandler::spawn_blocking(server::embed_server);
    });
}

/// Starts everything else: the core, the tray, the timers, and the window.
pub fn spawn_resolve() {
    spawn_resolve_with(ResolveOptions::default());
}

/// Like [`spawn_resolve`], with explicit subsystem switches.
pub fn spawn_resolve_with(options: ResolveOptions) {
    AsyncHandler::spawn(move || resolve_setup(options));
}

#[tracing::instrument(skip_all, level = "info")]
async fn resolve_setup(options: ResolveOptions) {
    logging!(
        info,
        Type::ClashVergeRev,
        "Version: {}",
        crate::platform_info::app_version()
    );

    // Migrate before windows or timers can change the loaded config.
    logging_error!(Type::Setup, init::migrate_short_update_intervals().await);

    init_startup_script().await;
    init_service_manager().await;
    let config_initialized = init_verge_config_before_window().await;
    init_window().await;
    feat::reconcile_startup_tun_availability().await;
    init_resources().await;
    if let Err(e) = init::init_dns_config().await {
        logging!(warn, Type::Setup, "DNS config initialization failed: {}", e);
    }
    if config_initialized {
        init_verge_config().await;
    }
    Config::verify_config_initialization().await;

    let start_core = options.start_core;
    let mock_running = options.mock_running;
    let core_init = AsyncHandler::spawn(move || async move {
        if mock_running {
            CoreManager::global().mark_mock_running();
        } else if start_core {
            init_core_manager().await;
        }
    });

    let tray_init = async {
        if options.start_tray {
            init_tray().await;
        }
    };

    let _ = futures::join!(core_init, tray_init, init_timer(), init_auto_backup(), init_hotkeys());

    Handle::refresh_clash();
    if options.start_tray {
        refresh_tray_menu().await;
    }
    resolve_done();
    // The UI waits for this before it reads anything: the configuration and
    // the core are in place by now.
    crate::core::notification::NotificationSystem::send_event(FrontendEvent::BackendReady);

    if let Some(link) = options.deep_link {
        AsyncHandler::spawn(move || async move {
            if let Err(error) = crate::utils::scheme::resolve_scheme(&link).await {
                logging!(error, Type::Config, "failed to resolve startup deep link: {error:#}");
            }
        });
    }
}

async fn init_resources() {
    logging_error!(Type::Setup, init::init_resources().await);
}

async fn init_startup_script() {
    logging_error!(Type::Setup, init::startup_script().await);
}

async fn init_timer() {
    logging_error!(Type::Setup, Timer::global().init().await);
}

async fn init_auto_backup() {
    auto_backup::init().await;
}

async fn init_hotkeys() {
    if let Err(error) = crate::core::hotkey::Hotkey::global().init().await {
        logging!(warn, Type::Hotkey, "global shortcut registration skipped: {error:#}");
    }
}

/// Ends the application the clean way when the session manager asks for it.
pub fn init_signal() {
    logging!(debug, Type::Setup, "Initializing signal handlers...");
    clash_verge_signal::register(feat::quit);
}

async fn init_tray() {
    logging_error!(Type::Setup, Tray::global().init().await);
}

async fn init_verge_config() {
    logging_error!(Type::Setup, Config::init_runtime_config().await);
}

async fn init_verge_config_before_window() -> bool {
    let result = Config::init_config_before_window().await;
    let success = result.is_ok();
    logging_error!(Type::Setup, result);
    success
}

async fn init_service_manager() {
    clash_verge_service_ipc::set_config(Some(ServiceManager::config())).await;

    SERVICE_MANAGER.detect_startup_status().await;
}

async fn init_core_manager() -> bool {
    match CoreManager::global().init().await {
        Ok(initialized) => initialized,
        Err(error) => {
            logging!(error, Type::Setup, "core manager initialization failed: {error:#}");
            CoreManager::global().record_startup_error(CoreFailure::StartFailed(format!("{error:#}")));
            Handle::notice(NoticeStatus::CoreStartError, "");
            false
        }
    }
}

async fn refresh_tray_menu() {
    logging_error!(Type::Setup, Tray::global().update_part().await);
}

async fn init_window() {
    let is_silent_start = Config::verge().await.data_arc().enable_silent_start.unwrap_or(false);
    WindowManager::create_window(!is_silent_start).await;
}

fn resolve_done() {
    RESOLVE_DONE.store(true, Ordering::Release);
}

/// Whether the start has come to its end: what depends on the configuration
/// being loaded waits for this.
pub fn is_resolve_done() -> bool {
    RESOLVE_DONE.load(Ordering::Acquire)
}

#[cfg(test)]
mod startup_tests {
    use super::{
        SingletonDisposition, StartupAction, handle_singleton_startup, language_from_verge_yaml,
        theme_mode_from_verge_yaml,
    };
    use std::cell::Cell;

    #[test]
    fn the_saved_language_is_read_from_the_verge_config() {
        assert_eq!(
            language_from_verge_yaml("language: zh\ntheme_mode: system\n"),
            Some("zh".to_owned())
        );
        // A config written by an older version has no language yet.
        assert_eq!(language_from_verge_yaml("theme_mode: system\n"), None);
        assert_eq!(language_from_verge_yaml("language: \"\"\n"), None);
        assert_eq!(language_from_verge_yaml("not: [valid"), None);
    }

    #[test]
    fn the_saved_theme_mode_is_read_from_the_verge_config() {
        assert_eq!(
            theme_mode_from_verge_yaml("language: en\ntheme_mode: dark\n"),
            Some("dark".to_owned())
        );
        // A config without one, or with nothing in it, has the session's theme.
        assert_eq!(theme_mode_from_verge_yaml("language: en\n"), None);
        assert_eq!(theme_mode_from_verge_yaml("theme_mode: \"\"\n"), None);
        assert_eq!(theme_mode_from_verge_yaml("not: [valid"), None);
    }

    #[test]
    fn secondary_instance_exits_quietly_and_successfully() {
        let reported = Cell::new(false);
        let action = handle_singleton_startup(Ok(SingletonDisposition::Secondary), |_| reported.set(true));

        assert_eq!(action, StartupAction::ExitSuccess);
        assert!(!reported.get());
    }

    #[test]
    fn fatal_singleton_error_is_reported_and_fails_startup() {
        let reported = Cell::new(false);
        let action = handle_singleton_startup(Err(anyhow::anyhow!("listener failed")), |_| reported.set(true));

        assert_eq!(action, StartupAction::ExitFailure);
        assert!(reported.get());
    }
}
