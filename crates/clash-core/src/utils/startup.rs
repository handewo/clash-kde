// Ported from Clash Verge Rev, `src-tauri/src/utils/startup.rs` (GPL-3.0-only).

use crate::utils::dirs;
use anyhow::{Context as _, Result};
use chrono::Local;
use std::{
    fs::OpenOptions,
    io::Write as _,
    path::{Path, PathBuf},
};

const STARTUP_LOG_FILE: &str = "startup.log";

/// Records why the application could not start and returns the text to show
/// to the user.
///
/// Nothing is shown here: at this point no toolkit is up, so how the text
/// reaches the user is for the application to decide.
pub fn report_error(error: &anyhow::Error) -> String {
    let detail = format!("{error:#}");
    eprintln!("[clash-kde] startup failed: {detail}");

    let log_result = startup_log_path().and_then(|path| {
        append_error(&path, &detail).with_context(|| format!("startup log {}", path.display()))?;
        Ok(path)
    });
    match log_result {
        Ok(path) => format!(
            "Clash KDE could not start.\n\n{detail}\n\nDiagnostic log:\n{}",
            path.display()
        ),
        Err(log_error) => {
            eprintln!("[clash-kde] failed to write startup log: {log_error:#}");
            format!("Clash KDE could not start.\n\n{detail}\n\nThe diagnostic log could not be written:\n{log_error:#}")
        }
    }
}

fn startup_log_path() -> Result<PathBuf> {
    Ok(dirs::preinit_app_data_dir()?.join("logs").join(STARTUP_LOG_FILE))
}

fn append_error(path: &Path, detail: &str) -> Result<()> {
    let parent = path.parent().context("startup log has no parent directory")?;
    std::fs::create_dir_all(parent).context("failed to create startup log directory")?;

    let mut options = OpenOptions::new();
    options.create(true).append(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt as _;
        options.mode(0o600);
    }
    let mut file = options.open(path).context("failed to open startup log")?;
    writeln!(
        file,
        "[{}] ERROR [Startup] {detail}",
        Local::now().format("%Y-%m-%d %H:%M:%S%.3f")
    )
    .context("failed to write startup log")?;
    file.flush().context("failed to flush startup log")?;
    Ok(())
}
