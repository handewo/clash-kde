// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Process entry: environment normalisation, backend boot, Qt setup, event loop.

use crate::{APP_ID, QML_MODULE_PATH, adapters, bridge, cli, cli::Command, locale, smoke};
use clash_core::boot::{self, ResolveOptions, StartupAction};
use clash_core::runtime::AsyncHandler;
use cxx_qt_lib::{QGuiApplication, QQmlApplicationEngine, QQuickStyle, QUrl};
use kde_platform::notifier::{Notice, Notifier};
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::sync::atomic::{AtomicUsize, Ordering};
use tokio::runtime::{Handle, Runtime};

/// The largest worker pool the backend gets, however many cores there are.
const MAX_WORKERS: usize = 4;

/// The exit code of an unusable command line.
const EXIT_USAGE: u8 = 2;

/// Starts the application and returns the process exit code.
pub fn run() -> ExitCode {
    let command = match cli::parse(std::env::args_os().skip(1)) {
        Ok(command) => command,
        Err(error) => {
            eprintln!("clash-kde: {error}\n\n{}", cli::usage());
            return ExitCode::from(EXIT_USAGE);
        }
    };

    // The privileged step of a core upgrade runs as the administrator, with nothing of the
    // application set up: no environment of the desktop, no runtime, no Qt.
    if let Command::InstallCore(options) = &command {
        return install_core(options);
    }

    // Has to come before anything else that follows: the environment can only be changed
    // while the process is still single-threaded.
    kde_platform::env::normalise_desktop_environment();

    let (is_smoke, start_core, mock_mihomo, explicit_data_dir, deep_link) = match &command {
        Command::Help => {
            println!("{}", cli::usage());
            return ExitCode::SUCCESS;
        }
        Command::Notify(notice) => return notify(notice),
        // Answered above, before anything was set up.
        Command::InstallCore(_) => unreachable!("the privileged step was answered above"),
        Command::Smoke(options) => {
            smoke::install(options);
            (true, false, true, options.data_dir.clone(), None)
        }
        Command::Run(options) => (
            false,
            !options.no_core && !options.mock_mihomo,
            options.mock_mihomo,
            options.data_dir.clone(),
            options.deep_link.clone(),
        ),
    };

    // Isolate XDG directories when requested (`--data-dir` or `--smoke`) while
    // the process is still single-threaded.
    let owned_temp_root = match configure_isolation(is_smoke, explicit_data_dir.as_deref()) {
        Ok(root) => root,
        Err(error) => {
            eprintln!("clash-kde: {error}");
            return ExitCode::FAILURE;
        }
    };

    // The toolkit, its translations and fontconfig read the locale once, at
    // start-up: line it up with the UI language while no other thread exists.
    let language = smoke::language().map_or_else(clash_core::boot::configured_language, |language| {
        Some(language.to_owned())
    });
    // SAFETY: still the only thread.
    unsafe { locale::sync(language.as_deref()) };

    let exit_code = run_application(is_smoke, start_core, mock_mihomo, deep_link);

    if let Some(temp_root) = owned_temp_root {
        let _ = std::fs::remove_dir_all(&temp_root);
    }
    exit_code
}

/// Puts a new core beside the application (`clash_core::feat::install_core`): the body of
/// `--install-core`. The application that asked for it shows the reason it prints; the exit
/// code says whether the core was put in place.
fn install_core(options: &cli::InstallCoreOptions) -> ExitCode {
    let executable = match std::env::current_exe() {
        Ok(executable) => executable,
        Err(error) => {
            eprintln!("clash-kde: could not locate the application's executable: {error}");
            return ExitCode::FAILURE;
        }
    };
    let request = clash_core::feat::CoreInstall {
        name: options.core.clone(),
        file: options.file.clone(),
        digest: options.sha256.clone(),
        approved: options.approved,
        gid: options.gid.unwrap_or(0),
    };
    let installer = clash_core::feat::service_installer_beside(&executable);
    match clash_core::feat::install_core(&executable, &installer, &request) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            eprintln!("clash-kde: the core was not put in place: {error:#}");
            ExitCode::FAILURE
        }
    }
}

fn run_application(is_smoke: bool, start_core: bool, mock_mihomo: bool, deep_link: Option<String>) -> ExitCode {
    clash_core::platform_info::init(env!("CARGO_PKG_VERSION"));

    let handle = match install_runtime() {
        Ok(handle) => handle,
        Err(error) => {
            eprintln!("clash-kde: {error}");
            return ExitCode::FAILURE;
        }
    };
    // Lets plain `tokio::spawn` work on this thread too, as it did in the
    // application this one is ported from.
    let _guard = handle.enter();

    // 1. Single-instance check before any toolkit exists (forwards deep links to
    // an existing instance when one is already running).
    let mut singleton_message = None;
    let action = boot::handle_singleton_startup(
        AsyncHandler::block_on({
            let link = deep_link.clone();
            async move { boot::check_singleton_with_deep_link(link.as_deref()).await }
        }),
        |error| {
            singleton_message = Some(clash_core::utils::startup::report_error(error));
        },
    );
    match action {
        StartupAction::Continue => {}
        StartupAction::ExitSuccess => return ExitCode::SUCCESS,
        StartupAction::ExitFailure => {
            if let Some(message) = singleton_message {
                notify_startup_error(&message);
            }
            return ExitCode::FAILURE;
        }
    }

    // 2. Optional in-process mock mihomo server (installed before `boot::prepare`
    // so the global client points at its unix socket).
    let _mock_server = if mock_mihomo {
        let sock = clash_core::utils::dirs::sidecar_ipc_path()
            .unwrap_or_else(|_| std::env::temp_dir().join(format!("clash-kde-mock-{}.sock", std::process::id())));
        match mihomo_client::mock::MockServer::start(sock) {
            Ok(server) => match server.client() {
                Ok(client) => {
                    let _ = mihomo_client::install_global(client);
                    Some(server)
                }
                Err(error) => {
                    eprintln!("clash-kde: failed to build mock mihomo client: {error}");
                    return ExitCode::FAILURE;
                }
            },
            Err(error) => {
                eprintln!("clash-kde: failed to start mock mihomo server: {error}");
                return ExitCode::FAILURE;
            }
        }
    } else {
        None
    };

    // 3. Directories, config templates, logger and mihomo client before Qt.
    if let Err(error) = boot::prepare() {
        let message = clash_core::utils::startup::report_error(&error);
        notify_startup_error(&message);
        return ExitCode::FAILURE;
    }

    // 3. Qt application & desktop ports.
    if std::env::var_os("QT_QUICK_CONTROLS_STYLE").is_none() {
        QQuickStyle::set_style(&"org.kde.desktop".into());
    }
    QGuiApplication::set_desktop_file_name(&APP_ID.into());

    let mut app = QGuiApplication::new();
    let Some(app) = app.as_mut() else {
        return ExitCode::FAILURE;
    };

    // From here on this is the Qt thread, so the platform helper is callable.
    bridge::platform::ffi::setApplicationIdentity("clash-kde", "clash-kde", APP_ID);
    bridge::platform::ffi::ensureIconTheme();
    bridge::platform::ffi::setApplicationIcon(kde_platform::icons::icons().application_png);
    // Arabic and Persian read from the right: their interface is laid out from
    // there, decided by the language shown, before the window exists.
    bridge::platform::ffi::setLayoutDirection(locale::interface_language_reads_right_to_left());
    bridge::platform::ffi::installQtTranslations();
    // A theme of the application's own is in force before the window exists.
    bridge::platform::set_color_scheme(
        &clash_core::boot::configured_theme_mode().unwrap_or_else(|| "system".to_owned()),
    );

    // Install ports before loading QML so any event or window request has a
    // destination.
    adapters::install(is_smoke);

    let mut engine = QQmlApplicationEngine::new();
    if let Some(engine) = engine.as_mut() {
        engine.load(&QUrl::from(&format!("{QML_MODULE_PATH}/qml/Main.qml")));
    }

    // 4. Start embedded server, signal handlers, and asynchronous backend boot.
    boot::setup_sync();
    if !is_smoke {
        boot::init_signal();
    }
    boot::spawn_resolve_with(ResolveOptions {
        start_core,
        start_tray: true,
        mock_running: mock_mihomo,
        deep_link,
    });
    crate::dbus_api::start(is_smoke);
    if is_smoke {
        smoke::arm_watchdog();
    }

    // `exec` blocks until `QCoreApplication::exit` is called on any thread.
    let code = app.exec();
    crate::dbus_api::stop();
    adapters::shutdown();
    ExitCode::from(code.clamp(0, 255) as u8)
}

/// Sets `XDG_DATA_HOME` / `XDG_CONFIG_HOME` when `--data-dir` or `--smoke` is
/// active. Returns `Some(path)` when a temporary directory was created and
/// should be cleaned up on exit.
fn configure_isolation(is_smoke: bool, explicit_data_dir: Option<&Path>) -> Result<Option<PathBuf>, String> {
    let (root, owned) = match explicit_data_dir {
        Some(dir) => (dir.to_path_buf(), None),
        None if is_smoke => {
            let temp = std::env::temp_dir().join(format!("clash-kde-smoke-{}", std::process::id()));
            (temp.clone(), Some(temp))
        }
        None => return Ok(None),
    };
    let data = root.join("data");
    let config = root.join("config");
    std::fs::create_dir_all(&data)
        .and_then(|()| std::fs::create_dir_all(&config))
        .map_err(|error| format!("could not create isolated dirs under {}: {error}", root.display()))?;
    // SAFETY: called at the start of `run`, before any other thread exists.
    unsafe {
        std::env::set_var("XDG_DATA_HOME", &data);
        std::env::set_var("XDG_CONFIG_HOME", &config);
    }
    Ok(owned)
}

/// Best-effort notification when startup fails before the Qt window exists.
fn notify_startup_error(message: &str) {
    let notice = Notice {
        summary: format!("{} could not start", crate::APP_NAME),
        body: message.to_owned(),
    };
    AsyncHandler::block_on(async move {
        if let Ok(notifier) = Notifier::connect(crate::identity()).await {
            let _ = notifier.notify(&notice).await;
        }
    });
}

/// Shows one notification and exits: a check of the notification path on a
/// real session.
fn notify(notice: &Notice) -> ExitCode {
    let handle = match install_runtime() {
        Ok(handle) => handle,
        Err(error) => {
            eprintln!("clash-kde: {error}");
            return ExitCode::FAILURE;
        }
    };
    let _guard = handle.enter();

    let notice = notice.clone();
    // Without a notification server D-Bus may try to activate one, and report
    // that failure here; one message covers both cases.
    let shown = AsyncHandler::block_on(async move {
        let notifier = Notifier::connect(crate::identity()).await?;
        notifier.notify(&notice).await
    });
    match shown {
        Ok(id) => {
            eprintln!("clash-kde: notification {id} shown");
            ExitCode::SUCCESS
        }
        Err(error) => {
            eprintln!("clash-kde: could not show the notification: {error}");
            ExitCode::FAILURE
        }
    }
}

/// Starts the runtime the backend and the desktop adapters run on, and makes it
/// the one [`clash_core::runtime::AsyncHandler`] uses.
fn install_runtime() -> Result<Handle, std::io::Error> {
    let runtime = backend_runtime()?;
    let handle = runtime.handle().clone();
    // `run` is the only caller, so this cannot be a second install.
    let _ = AsyncHandler::install(runtime);
    Ok(handle)
}

/// A runtime of at most [`MAX_WORKERS`] threads, as the application this one is
/// ported from used.
fn backend_runtime() -> Result<Runtime, std::io::Error> {
    let parallelism = std::thread::available_parallelism().map_or(1, |n| n.get());
    let workers = parallelism.min(MAX_WORKERS);

    tokio::runtime::Builder::new_multi_thread()
        .worker_threads(workers)
        .max_blocking_threads(2 * workers)
        .enable_all()
        .thread_name_fn(|| {
            static ID: AtomicUsize = AtomicUsize::new(0);
            let id = ID.fetch_add(1, Ordering::Relaxed);
            format!("clash-kde-runtime-{id}")
        })
        .build()
}
