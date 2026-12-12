// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Starting with the session, through an XDG autostart entry.

use crate::AppIdentity;
use std::fs;
use std::io;
use std::path::PathBuf;

/// Creates or removes the autostart entry so that the current executable is (or
/// is no longer) started with the session.
pub fn set_enabled(identity: &AppIdentity, enabled: bool) -> io::Result<()> {
    let path = entry_path(identity)?;
    if !enabled {
        return match fs::remove_file(&path) {
            Err(error) if error.kind() == io::ErrorKind::NotFound => Ok(()),
            result => result,
        };
    }

    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let executable = std::env::current_exe()?;
    fs::write(&path, desktop_entry(identity, &[executable]))
}

/// Whether the autostart entry currently exists.
pub fn is_enabled(identity: &AppIdentity) -> bool {
    entry_path(identity).is_ok_and(|path| path.exists())
}

/// The text of a desktop entry that runs `command`.
pub fn desktop_entry(identity: &AppIdentity, command: &[PathBuf]) -> String {
    let mut lines = vec![
        "[Desktop Entry]".to_owned(),
        "Type=Application".to_owned(),
        format!("Name={}", identity.display_name),
        "Comment=Proxy client".to_owned(),
        format!("Exec={}", quote_for_exec(command)),
        format!("Icon={}", identity.icon_name),
        "Terminal=false".to_owned(),
    ];
    lines.push(String::new());
    lines.join("\n")
}

fn entry_path(identity: &AppIdentity) -> io::Result<PathBuf> {
    let config = dirs::config_dir()
        .ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, "neither XDG_CONFIG_HOME nor HOME is set"))?;
    Ok(config.join("autostart").join(format!("{}.desktop", identity.app_id)))
}

/// Renders a command line for the `Exec` key of a desktop entry.
///
/// The specification's escaping is minimal, so each argument is wrapped in
/// double quotes with backslashes and quotes escaped.
fn quote_for_exec(command: &[PathBuf]) -> String {
    command
        .iter()
        .map(|argument| {
            let mut quoted = String::from("\"");
            for character in argument.to_string_lossy().chars() {
                if matches!(character, '\\' | '"') {
                    quoted.push('\\');
                }
                quoted.push(character);
            }
            quoted.push('"');
            quoted
        })
        .collect::<Vec<_>>()
        .join(" ")
}

#[cfg(test)]
mod tests {
    use super::{desktop_entry, quote_for_exec};
    use std::path::PathBuf;

    #[test]
    fn a_plain_path_is_quoted_once() {
        assert_eq!(
            quote_for_exec(&[PathBuf::from("/usr/bin/clash-kde")]),
            "\"/usr/bin/clash-kde\""
        );
    }

    #[test]
    fn special_characters_are_escaped() {
        assert_eq!(
            quote_for_exec(&[PathBuf::from("/opt/a \"b\"\\c")]),
            "\"/opt/a \\\"b\\\"\\\\c\""
        );
    }

    #[test]
    fn the_entry_has_every_required_key() {
        let identity = crate::AppIdentity::new(
            "io.github.handewo.clash-kde",
            "Clash KDE",
            "io.github.handewo.clash-kde",
        );
        let entry = desktop_entry(&identity, &[PathBuf::from("/usr/bin/clash-kde")]);
        for line in [
            "[Desktop Entry]",
            "Type=Application",
            "Name=Clash KDE",
            "Exec=\"/usr/bin/clash-kde\"",
            "Icon=io.github.handewo.clash-kde",
        ] {
            assert!(
                entry.lines().any(|entry_line| entry_line == line),
                "{line} missing from:\n{entry}"
            );
        }
    }
}
