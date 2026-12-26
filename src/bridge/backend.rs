// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The one QObject the QML UI talks to.
//!
//! The wire contract is JSON carried as strings: QML never sees a Rust type,
//! and Rust never sees a QML one. Command names are the snake_case function
//! names in `clash_core::api`, and event names / payload shapes match Clash
//! Verge Rev's contract.

use core::pin::Pin;
use cxx_qt::Threading;
use cxx_qt_lib::QString;

#[cxx_qt::bridge]
pub mod qobject {
    unsafe extern "C++" {
        include!("cxx-qt-lib/qstring.h");
        type QString = cxx_qt_lib::QString;
    }

    unsafe extern "RustQt" {
        #[qobject]
        #[qml_element]
        #[qml_singleton]
        #[qproperty(bool, ready)]
        #[qproperty(bool, smoke)]
        #[qproperty(QString, smoke_dir, cxx_name = "smokeDir")]
        #[qproperty(QString, smoke_language, cxx_name = "smokeLanguage")]
        #[qproperty(bool, tray_available, cxx_name = "trayAvailable")]
        #[qproperty(QString, app_version, cxx_name = "appVersion")]
        #[qproperty(QString, startup_error, cxx_name = "startupError")]
        type Backend = super::BackendRust;

        /// Run a backend command; the answer arrives as the `reply` signal.
        #[qinvokable]
        #[cxx_name = "call"]
        fn call(self: Pin<&mut Backend>, id: i64, command: QString, args: QString);

        /// Stops an active mihomo websocket stream by id (UUID string).
        #[qinvokable]
        #[cxx_name = "streamClose"]
        fn stream_close(self: Pin<&mut Backend>, id: QString);

        /// Captures the main window to a PNG at `path`; returns false if there
        /// is no visible window yet.
        #[qinvokable]
        #[cxx_name = "captureWindow"]
        fn capture_window(self: Pin<&mut Backend>, path: QString) -> bool;

        /// Starts clean application shutdown (stops core, clears system proxy,
        /// shuts down tray, exits event loop).
        #[qinvokable]
        #[cxx_name = "requestQuit"]
        fn request_quit(self: Pin<&mut Backend>);

        /// Ends a `--smoke` run with the given verdict; see `smoke.rs`.
        #[qinvokable]
        #[cxx_name = "smokeFinish"]
        fn smoke_finish(self: Pin<&mut Backend>, ok: bool, report: QString);

        /// Hook of the headless self-test (`--smoke`): writes `text` to the file
        /// at `path`, making the folders on the way. Only inside the run's own
        /// folders, its screenshot folder and its data: says whether it did.
        #[qinvokable]
        #[cxx_name = "smokeWriteFile"]
        fn smoke_write_file(self: Pin<&mut Backend>, path: QString, text: QString) -> bool;

        /// Hook of the headless self-test: the text of the file at `path`, as
        /// far as it lies in one of those folders; empty otherwise and outside a run.
        #[qinvokable]
        #[cxx_name = "smokeReadFile"]
        fn smoke_read_file(self: Pin<&mut Backend>, path: QString) -> QString;

        /// Returns the bundled locale JSON object for `lang` (falling back to `"en"`).
        #[qinvokable]
        #[cxx_name = "localeJson"]
        fn locale_json(self: Pin<&mut Backend>, lang: QString) -> QString;

        /// Returns the name of the bundled locale that `tag` names, `"en"` for
        /// one that is not bundled (`"zh-TW"` is `"zhtw"`).
        #[qinvokable]
        #[cxx_name = "normalizeLocale"]
        fn normalize_locale(self: Pin<&mut Backend>, tag: QString) -> QString;

        /// Returns the languages the Settings offer, as a JSON array of
        /// `{"code", "name"}` objects.
        #[qinvokable]
        #[cxx_name = "languagesJson"]
        fn languages_json(self: Pin<&mut Backend>) -> QString;

        /// Returns the address of the release page of the privileged service
        /// the application ships, from where the build took it.
        #[qinvokable]
        #[cxx_name = "serviceReleaseUrl"]
        fn service_release_url(self: Pin<&mut Backend>) -> QString;

        /// Returns the releases page of the core on GitHub, from where an upgrade takes a new core.
        #[qinvokable]
        #[cxx_name = "coreReleaseUrl"]
        fn core_release_url(self: Pin<&mut Backend>) -> QString;

        /// Returns the release on GitHub from where the core downloads its GeoData.
        #[qinvokable]
        #[cxx_name = "geodataUrl"]
        fn geodata_url(self: Pin<&mut Backend>) -> QString;

        /// Applies `"light"`, `"dark"`, or `"system"` color scheme override via Qt 6 StyleHints.
        #[qinvokable]
        #[cxx_name = "setColorScheme"]
        fn set_color_scheme(self: Pin<&mut Backend>, mode: QString);

        /// Splits what was typed as the addresses to leave out of the TUN
        /// routes and tells the CIDR blocks from the others, as
        /// `{"addresses": [...], "invalid": [...]}`.
        #[qinvokable]
        #[cxx_name = "routeExcludeAddresses"]
        fn route_exclude_addresses(self: Pin<&mut Backend>, text: QString) -> QString;

        #[qsignal]
        fn reply(self: Pin<&mut Backend>, id: i64, ok: bool, result: QString, error: QString);

        /// A backend → UI event; `name` and `payload` are Clash Verge Rev's
        /// contract names and JSON payloads. Not called `event`: that would
        /// hide `QObject::event`.
        #[qsignal]
        #[cxx_name = "backendEvent"]
        fn backend_event(self: Pin<&mut Backend>, name: QString, payload: QString);

        /// A batch of JSON frames from an open mihomo websocket stream.
        #[qsignal]
        #[cxx_name = "streamMessage"]
        fn stream_message(self: Pin<&mut Backend>, id: QString, payload: QString);

        /// Emitted once a mihomo websocket stream ends.
        #[qsignal]
        #[cxx_name = "streamClosed"]
        fn stream_closed(self: Pin<&mut Backend>, id: QString, reason: QString);
    }

    // Enables `qt_thread()`, the handle that queues closures onto the Qt thread.
    impl cxx_qt::Threading for Backend {}
    // Runs as soon as QML creates the singleton.
    impl cxx_qt::Initialize for Backend {}
}

/// Everything long-lived lives in the backend's own singletons, so this struct
/// holds only what the bridge itself needs.
pub struct BackendRust {
    ready: bool,
    smoke: bool,
    smoke_dir: QString,
    smoke_language: QString,
    tray_available: bool,
    app_version: QString,
    startup_error: QString,
}

impl Default for BackendRust {
    fn default() -> Self {
        let smoke_dir =
            crate::smoke::output_dir().map_or_else(QString::default, |dir| dir.to_string_lossy().into_owned().into());
        Self {
            ready: false,
            smoke: crate::smoke::active(),
            smoke_dir,
            smoke_language: crate::smoke::language().map_or_else(QString::default, |language| language.into()),
            tray_available: false,
            app_version: env!("CARGO_PKG_VERSION").into(),
            startup_error: QString::default(),
        }
    }
}

/// The file at `path` while a `--smoke` run is active and the path lies in one
/// of the run's own folders: the one for its screenshots, or the data
/// directory the run keeps to itself.
fn smoke_file(path: &str) -> Option<std::path::PathBuf> {
    let path = std::path::PathBuf::from(path);
    let own = [
        crate::smoke::output_dir().map(std::path::Path::to_path_buf),
        clash_core::utils::dirs::app_home_dir().ok(),
    ];
    (crate::smoke::active() && own.iter().flatten().any(|folder| path.starts_with(folder))).then_some(path)
}

impl cxx_qt::Initialize for qobject::Backend {
    /// Hands the Qt thread handle to the rest of the process before anything can
    /// try to use it, and flushes any events emitted before initialization.
    fn initialize(self: Pin<&mut Self>) {
        crate::main_thread::install(&self);
        crate::adapters::flush_pending_events();
    }
}

impl qobject::Backend {
    pub fn call(self: Pin<&mut Self>, id: i64, command: QString, args: QString) {
        let qt_thread = self.qt_thread();
        let command = command.to_string();
        let args_text = args.to_string();
        clash_core::runtime::AsyncHandler::spawn(move || async move {
            let parsed = if args_text.trim().is_empty() {
                Ok(serde_json::json!({}))
            } else {
                serde_json::from_str::<serde_json::Value>(&args_text)
            };
            let (ok, result, error) = match parsed {
                Ok(value) => match clash_core::api::dispatch(&command, value).await {
                    Ok(answer) => (true, answer.to_string(), String::new()),
                    Err(failure) => {
                        let encoded = serde_json::to_string(&failure)
                            .unwrap_or_else(|_| serde_json::json!({ "detail": failure.detail }).to_string());
                        (false, "null".to_owned(), encoded)
                    }
                },
                Err(parse_error) => (
                    false,
                    "null".to_owned(),
                    serde_json::json!({ "detail": format!("invalid JSON arguments: {parse_error}") }).to_string(),
                ),
            };
            // Fails only once the UI is gone; then nobody is waiting for the reply.
            let _ = qt_thread.queue(move |mut backend| {
                backend.as_mut().reply(id, ok, result.into(), error.into());
            });
        });
    }

    pub fn stream_close(self: Pin<&mut Self>, id: QString) {
        let id = id.to_string();
        if id.is_empty() {
            return;
        }
        clash_core::runtime::AsyncHandler::spawn(move || async move {
            let _ = clash_core::api::dispatch("mihomo_stream_close", serde_json::json!({ "id": id })).await;
        });
    }

    pub fn capture_window(self: Pin<&mut Self>, path: QString) -> bool {
        crate::bridge::platform::ffi::grabMainWindow(path.to_string())
    }

    pub fn request_quit(self: Pin<&mut Self>) {
        clash_core::runtime::AsyncHandler::spawn(|| async {
            let _ = clash_core::api::dispatch("exit_app", serde_json::json!({})).await;
        });
    }

    pub fn smoke_finish(self: Pin<&mut Self>, ok: bool, report: QString) {
        crate::smoke::finish(ok, &report.to_string());
    }

    pub fn smoke_write_file(self: Pin<&mut Self>, path: QString, text: QString) -> bool {
        match (smoke_file(&path.to_string()), text.to_string()) {
            (Some(path), text) => {
                let Some(folder) = path.parent() else {
                    return false;
                };
                std::fs::create_dir_all(folder)
                    .and_then(|()| std::fs::write(path, text))
                    .is_ok()
            }
            (None, _) => false,
        }
    }

    pub fn smoke_read_file(self: Pin<&mut Self>, path: QString) -> QString {
        smoke_file(&path.to_string())
            .and_then(|path| std::fs::read_to_string(path).ok())
            .map_or_else(QString::default, QString::from)
    }

    pub fn locale_json(self: Pin<&mut Self>, lang: QString) -> QString {
        let code = crate::i18n::normalize_locale(&lang.to_string());
        crate::i18n::locale_json(code).into()
    }

    pub fn normalize_locale(self: Pin<&mut Self>, tag: QString) -> QString {
        crate::i18n::normalize_locale(&tag.to_string()).into()
    }

    pub fn languages_json(self: Pin<&mut Self>) -> QString {
        crate::i18n::languages_json().into()
    }

    pub fn service_release_url(self: Pin<&mut Self>) -> QString {
        clash_core::platform_info::service_release_url().into()
    }

    pub fn core_release_url(self: Pin<&mut Self>) -> QString {
        clash_core::platform_info::core_release_url().into()
    }

    pub fn geodata_url(self: Pin<&mut Self>) -> QString {
        clash_core::platform_info::geodata_url().into()
    }

    pub fn set_color_scheme(self: Pin<&mut Self>, mode: QString) {
        crate::bridge::platform::set_color_scheme(&mode.to_string());
    }

    pub fn route_exclude_addresses(self: Pin<&mut Self>, text: QString) -> QString {
        crate::tun::route_exclude_addresses(&text.to_string()).to_json().into()
    }
}
