// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The headless self-test behind `--smoke`.
//!
//! `SmokeRunner.qml` lives next to the real window, checks it and reports
//! through `Backend.smokeFinish`. This module arms the watchdog that fails the
//! run if that never happens, and writes the screenshot and `report.json`.

use crate::{bridge::platform, cli::SmokeOptions, main_thread};
use std::path::Path;
use std::sync::OnceLock;
use std::time::Duration;

static OPTIONS: OnceLock<SmokeOptions> = OnceLock::new();

/// The run timed out before the UI reported.
pub const EXIT_TIMEOUT: i32 = 2;
/// The UI never loaded, so nothing could report.
pub const EXIT_NOT_LOADED: i32 = 3;

const REPORT_FILE: &str = "report.json";
const SCREENSHOT_FILE: &str = "main.png";

/// Records the options of the smoke run that is starting.
pub fn install(options: &SmokeOptions) {
    let _ = OPTIONS.set(options.clone());
}

/// Whether this is a smoke run. Read while the `Backend` singleton is created.
pub fn active() -> bool {
    OPTIONS.get().is_some()
}

/// Directory for the screenshot and the report; `None` outside a smoke run.
pub fn output_dir() -> Option<&'static Path> {
    OPTIONS.get().map(|options| options.output_dir.as_path())
}

/// Language the smoke run leaves the UI in after its checks; `None` keeps
/// English. Drives the process locale as well, so the screenshots show the
/// fonts of that language.
pub fn language() -> Option<&'static str> {
    OPTIONS.get().and_then(|options| options.language.as_deref())
}

/// Fails the run unless the UI reports within the configured timeout.
///
/// Must be called after the engine has been told to load the UI.
pub fn arm_watchdog() {
    let Some(timeout) = OPTIONS.get().map(|options| options.timeout) else {
        return;
    };
    std::thread::spawn(move || {
        std::thread::sleep(timeout);
        let queued = main_thread::queue(move |_| {
            eprintln!(
                "SMOKE: FAIL, the UI did not report within {:.2} s",
                timeout.as_secs_f64()
            );
            exit(EXIT_TIMEOUT);
        });
        if !queued {
            eprintln!("SMOKE: FAIL, the UI never loaded (no Backend singleton)");
            std::process::exit(EXIT_NOT_LOADED);
        }
        std::thread::sleep(Duration::from_secs(5));
        eprintln!("SMOKE: FAIL, the exit request was ignored");
        std::process::exit(EXIT_TIMEOUT);
    });
}

/// Ends the run. Called on the Qt thread from `Backend.smokeFinish`.
pub fn finish(ok: bool, report: &str) {
    let Some(output_dir) = output_dir() else {
        return;
    };

    let screenshot = output_dir.join(SCREENSHOT_FILE);
    // `grabMainWindow` is only valid on the Qt thread, which is where this runs.
    let captured = platform::ffi::grabMainWindow(screenshot.to_string_lossy().into_owned());

    let document =
        format!("{{\"ok\":{ok},\"screenshot\":\"{SCREENSHOT_FILE}\",\"captured\":{captured},\"checks\":{report}}}\n");
    if let Err(error) =
        std::fs::create_dir_all(output_dir).and_then(|()| std::fs::write(output_dir.join(REPORT_FILE), document))
    {
        eprintln!(
            "SMOKE: could not write {}: {error}",
            output_dir.join(REPORT_FILE).display()
        );
    }

    eprintln!(
        "SMOKE: {} checks={report} screenshot={}",
        if ok { "PASS" } else { "FAIL" },
        screenshot.display()
    );
    exit(i32::from(!(ok && captured)));
}

fn exit(code: i32) {
    platform::ffi::exitApp(code);
}
