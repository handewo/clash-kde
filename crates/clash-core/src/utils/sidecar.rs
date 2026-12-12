// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The binaries that ship next to the application: the cores and the tools of
//! the privileged service.
//!
//! Takes the place of the command runner Clash Verge Rev got from Tauri, which
//! found the same binaries by the same rule.

use anyhow::{Context as _, Result};
use std::path::{Path, PathBuf};

/// Where `name` is looked for: `CLASH_KDE_BIN_DIR` when set, otherwise next to
/// the running executable. No check is made, so that a caller can hash or
/// compare the path.
pub fn binary_path(name: &str) -> Result<PathBuf> {
    if let Some(directory) = std::env::var_os("CLASH_KDE_BIN_DIR")
        && !directory.is_empty()
    {
        return Ok(PathBuf::from(directory).join(name));
    }
    let directory = std::env::current_exe()
        .context("could not locate the application's executable")?
        .parent()
        .map(Path::to_path_buf)
        .context("the application's executable has no parent directory")?;
    Ok(directory.join(name))
}

/// A command that runs the binary `name` from next to the application.
pub fn command(name: &str) -> Result<tokio::process::Command> {
    let path = binary_path(name)?;
    if !path.is_file() {
        return Err(anyhow::anyhow!(
            "the binary `{name}` is not next to the application (looked at {}); \
             `scripts/fetch-runtime.sh` puts it there in a development tree",
            path.display()
        ));
    }
    Ok(tokio::process::Command::new(path))
}

#[cfg(test)]
// A test stops at the first thing that is not as it expected.
#[allow(clippy::expect_used, clippy::panic, clippy::unwrap_used)]
mod tests {
    use super::{binary_path, command};

    #[test]
    fn a_binary_next_to_the_application_is_found() {
        // The test binary itself stands in for a sidecar.
        let name = std::env::current_exe()
            .unwrap_or_else(|error| panic!("the test binary has a path: {error}"))
            .file_name()
            .unwrap_or_else(|| panic!("the test binary has a file name"))
            .to_string_lossy()
            .into_owned();

        assert!(binary_path(&name).expect("a path").is_file());
        command(&name).expect("the binary is there");
    }

    #[test]
    fn a_missing_binary_is_reported_with_where_it_was_expected() {
        let error = command("clash-kde-no-such-binary").expect_err("there is no such binary");
        assert!(error.to_string().contains("clash-kde-no-such-binary"), "{error:#}");
    }
}
