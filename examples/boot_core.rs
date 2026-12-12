// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Drives the real `clash-core` boot sequence with minimal ports and a
//! temporary data directory, verifying that the sidecar core starts, answers
//! through `clash_core::api::dispatch`, and shuts down cleanly.
//!
//! ```sh
//! cargo run --example boot_core
//! ```
//!
//! Because `clash_verge_service_ipc` enforces system-wide single-core exclusion
//! (via `ps -axo comm=` and `/tmp/clash-verge-service.core-execution.lock`),
//! running this alongside another active `verge-mihomo` instance requires
//! either closing that instance or running inside a private PID + `/tmp`
//! namespace.

use clash_core::api;
use clash_core::boot::{self, StartupAction};
use clash_core::ports::{self, AppControl, EventSink, Ports};
use clash_core::runtime::AsyncHandler;
use serde_json::{Value, json};
use std::os::unix::fs::PermissionsExt as _;
use std::path::Path;
use std::process::ExitCode;
use std::sync::atomic::{AtomicI32, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::Notify;

const READY_TIMEOUT: Duration = Duration::from_secs(15);

struct RecordingEvents {
    names: Mutex<Vec<String>>,
    ready: Arc<Notify>,
}

impl EventSink for RecordingEvents {
    fn emit(&self, name: &'static str, _payload: Value) {
        self.names
            .lock()
            .unwrap_or_else(|error| error.into_inner())
            .push(name.to_owned());
        if name == "clash://backend-ready" {
            self.ready.notify_one();
        }
    }
}

struct RecordingApp {
    exit_code: AtomicI32,
    exited: Arc<Notify>,
}

impl AppControl for RecordingApp {
    fn exit(&self, code: i32) {
        self.exit_code.store(code, Ordering::Release);
        self.exited.notify_one();
    }

    fn restart(&self) {}
}

fn set_env_if_unset(key: &str, value: &Path) {
    if std::env::var_os(key).is_none() {
        // SAFETY: called at the top of `main`, before any worker threads exist.
        unsafe {
            std::env::set_var(key, value);
        }
    }
}

fn main() -> ExitCode {
    let root = std::env::temp_dir().join(format!("clash-kde-boot-{}", std::process::id()));
    let data_home = root.join("data");
    let config_home = root.join("config");
    if let Err(error) = std::fs::create_dir_all(&data_home).and_then(|()| std::fs::create_dir_all(&config_home)) {
        eprintln!(
            "boot_core: could not create temp dirs under {}: {error}",
            root.display()
        );
        return ExitCode::from(2);
    }

    let manifest = Path::new(env!("CARGO_MANIFEST_DIR"));
    // SAFETY: still single-threaded before the tokio runtime is created.
    unsafe {
        std::env::set_var("XDG_DATA_HOME", &data_home);
        std::env::set_var("XDG_CONFIG_HOME", &config_home);
    }
    set_env_if_unset("CLASH_KDE_RESOURCES", &manifest.join("runtime/resources"));
    set_env_if_unset("CLASH_KDE_BIN_DIR", &manifest.join("runtime/bin"));
    kde_platform::env::normalise_desktop_environment();

    clash_core::platform_info::init(env!("CARGO_PKG_VERSION"));

    let runtime = match tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
    {
        Ok(runtime) => runtime,
        Err(error) => {
            eprintln!("boot_core: failed to build tokio runtime: {error}");
            let _ = std::fs::remove_dir_all(&root);
            return ExitCode::from(2);
        }
    };
    let handle = runtime.handle().clone();
    let _ = AsyncHandler::install(runtime);
    let _guard = handle.enter();

    let ready = Arc::new(Notify::new());
    let events = Arc::new(RecordingEvents {
        names: Mutex::new(Vec::new()),
        ready: Arc::clone(&ready),
    });
    let exited = Arc::new(Notify::new());
    let app = Arc::new(RecordingApp {
        exit_code: AtomicI32::new(-1),
        exited: Arc::clone(&exited),
    });
    let _ = ports::install(Ports::new().events(Arc::clone(&events) as _).app(Arc::clone(&app) as _));

    let result = run(ready, events, app, exited);
    let _ = std::fs::remove_dir_all(&root);

    match result {
        Ok(()) => {
            println!("boot_core: PASS");
            ExitCode::SUCCESS
        }
        Err(error) => {
            eprintln!("boot_core: FAIL: {error}");
            ExitCode::from(1)
        }
    }
}

fn run(
    ready: Arc<Notify>,
    events: Arc<RecordingEvents>,
    app: Arc<RecordingApp>,
    exited: Arc<Notify>,
) -> Result<(), String> {
    let singleton = AsyncHandler::block_on(boot::check_singleton());
    let mut singleton_err = None;
    let action = boot::handle_singleton_startup(singleton, |error| {
        singleton_err = Some(format!("{error:#}"));
    });
    if action != StartupAction::Continue {
        return Err(format!(
            "singleton check did not continue ({action:?}): {}",
            singleton_err.unwrap_or_default()
        ));
    }

    boot::prepare().map_err(|error| format!("boot::prepare failed: {error:#}"))?;

    let app_home = clash_core::utils::dirs::app_home_dir().map_err(|error| format!("{error:#}"))?;
    let home_mode = std::fs::metadata(&app_home)
        .map_err(|error| format!("stat {}: {error}", app_home.display()))?
        .permissions()
        .mode()
        & 0o777;
    if home_mode != 0o700 {
        return Err(format!(
            "expected app_home mode 0700, got {:04o} at {}",
            home_mode,
            app_home.display()
        ));
    }
    println!("ok  app_home created with mode {:04o}", home_mode);

    boot::setup_sync();
    boot::spawn_resolve();

    AsyncHandler::block_on(async move {
        tokio::time::timeout(READY_TIMEOUT, ready.notified())
            .await
            .map_err(|_| format!("backend did not emit clash://backend-ready within {READY_TIMEOUT:?}"))?;
        if !boot::is_resolve_done() {
            return Err("clash://backend-ready fired before is_resolve_done() became true".to_owned());
        }

        let seen = events.names.lock().unwrap_or_else(|error| error.into_inner()).clone();
        println!("ok  backend-ready received (events seen: {seen:?})");

        let runtime_state = call("get_runtime_state", json!({})).await?;
        let startup_error = call("get_core_startup_error", json!({})).await?;
        println!("    runtime_state = {runtime_state}");
        if !startup_error.is_null() {
            return Err(format!("core startup error: {startup_error}"));
        }
        let mode = runtime_state.get("mode").and_then(Value::as_str).unwrap_or_default();
        if mode != "Sidecar" {
            return Err(format!("expected running mode \"Sidecar\", got {mode:?}"));
        }
        println!("ok  running mode is {mode}");

        let version = call("mihomo_get_version", json!({})).await?;
        let version_str = version.get("version").and_then(Value::as_str).unwrap_or_default();
        if version_str.is_empty() {
            return Err(format!("mihomo_get_version returned no version: {version}"));
        }
        println!("ok  mihomo_get_version answered {version_str}");

        let clash_info = call("get_clash_info", json!({})).await?;
        let mixed_port = clash_info.get("mixed_port").and_then(Value::as_u64).unwrap_or(0);
        if mixed_port == 0 {
            return Err(format!("get_clash_info returned invalid mixed_port: {clash_info}"));
        }
        println!("ok  get_clash_info mixed_port={mixed_port}");

        let verge = call("get_verge_config", json!({})).await?;
        if !verge.is_object() {
            return Err(format!("get_verge_config did not return an object: {verge}"));
        }
        println!("ok  get_verge_config round-tripped");

        let socket = clash_core::utils::dirs::sidecar_ipc_path().map_err(|error| format!("{error:#}"))?;
        if !socket.exists() {
            return Err(format!("expected control socket at {}", socket.display()));
        }
        println!("ok  control socket present at {}", socket.display());

        // Clean shutdown through the real quit command.
        call("exit_app", json!({})).await?;
        tokio::time::timeout(Duration::from_secs(5), exited.notified())
            .await
            .map_err(|_| "AppControl::exit was not called during exit_app".to_owned())?;
        let exit_code = app.exit_code.load(Ordering::Acquire);
        if exit_code != 0 {
            return Err(format!("exit_app exited with code {exit_code}, expected 0"));
        }
        println!("ok  exit_app stopped the core and requested exit(0)");
        Ok(())
    })
}

async fn call(command: &str, args: Value) -> Result<Value, String> {
    api::dispatch(command, args)
        .await
        .map_err(|failure| format!("{command} failed: {failure:?}"))
}
