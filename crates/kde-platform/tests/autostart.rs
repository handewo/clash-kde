// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The autostart entry as it ends up on disk.
//!
//! This is its own test binary with a single test because it changes the
//! process environment: `XDG_CONFIG_HOME` points the entry at a throwaway
//! directory.

/// Where the entry is expected, relative to the isolated config directory.
const ENTRY: &str = "autostart/io.github.handewo.clash-kde.desktop";

#[test]
fn the_entry_is_written_on_enable_and_removed_on_disable() {
    let identity = kde_platform::AppIdentity::new(
        "io.github.handewo.clash-kde",
        "Clash KDE",
        "io.github.handewo.clash-kde",
    );
    // SAFETY: this is the only test in this binary, it starts no threads, and
    // the harness thread is blocked waiting for it.
    unsafe {
        let root = std::env::temp_dir().join(format!("clash-kde-autostart-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        std::fs::create_dir_all(&root).expect("the temporary directory is created");
        std::env::set_var("XDG_CONFIG_HOME", &root);

        assert!(!kde_platform::autostart::is_enabled(&identity));

        kde_platform::autostart::set_enabled(&identity, true).expect("the entry is written");
        let text = std::fs::read_to_string(root.join(ENTRY)).expect("the entry exists");
        let executable = std::env::current_exe().expect("the test binary has a path");
        let expected = format!("Exec=\"{}\"", executable.display());
        assert!(text.contains(&expected), "no {expected} in:\n{text}");
        assert!(text.contains("Icon=io.github.handewo.clash-kde"), "{text}");
        assert!(text.starts_with("[Desktop Entry]\n"), "{text}");
        assert!(kde_platform::autostart::is_enabled(&identity));

        kde_platform::autostart::set_enabled(&identity, false).expect("the entry is removed");
        assert!(!root.join(ENTRY).exists());
        assert!(!kde_platform::autostart::is_enabled(&identity));

        // Disabling twice is not an error.
        kde_platform::autostart::set_enabled(&identity, false).expect("removing a missing entry succeeds");

        let _ = std::fs::remove_dir_all(&root);
    }
}
