// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Command line options. Parsed before Qt starts, so Qt never sees them.

use kde_platform::notifier::Notice;
use std::ffi::OsString;
use std::path::PathBuf;
use std::time::Duration;

/// Everything the process can be asked to do.
#[derive(Debug, PartialEq, Eq)]
pub enum Command {
    /// Show the window and run until the user quits.
    Run(RunOptions),
    /// Headless self-test; see [`SmokeOptions`].
    Smoke(SmokeOptions),
    /// Show one desktop notification and exit. There to check the notification
    /// path on a real session.
    Notify(Notice),
    /// Put a new core beside the application, and hand it to the privileged
    /// service when asked; see [`InstallCoreOptions`].
    InstallCore(InstallCoreOptions),
    /// Print the usage and exit successfully.
    Help,
}

/// Options for an ordinary run.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct RunOptions {
    /// Isolate data and config under this directory instead of the user's XDG
    /// directories.
    pub data_dir: Option<PathBuf>,
    /// Start the UI and backend without launching the `verge-mihomo` sidecar.
    pub no_core: bool,
    /// Run an in-process unix-socket mock of the mihomo API instead of spawning
    /// `verge-mihomo`.
    pub mock_mihomo: bool,
    /// Optional `clash://` or `clash-verge://` subscription deep link passed as
    /// a positional argument by the desktop environment.
    pub deep_link: Option<String>,
}

/// Options of the headless self-test (`--smoke`).
///
/// A smoke run starts no core, writes no system proxy and no autostart entry. It
/// loads the real UI, lets it check itself, saves screenshots and exits.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SmokeOptions {
    /// Where the screenshots and `report.json` are written.
    pub output_dir: PathBuf,
    /// Optional explicit data directory (otherwise a fresh temporary directory).
    pub data_dir: Option<PathBuf>,
    /// The run fails if the UI has not finished checking itself by then.
    pub timeout: Duration,
    /// Language the UI is left in for the screenshots; English when `None`.
    pub language: Option<String>,
}

/// Options of `--install-core`, the privileged step of a core upgrade.
///
/// The application starts itself this way through `pkexec` where the folder of the
/// installed core is the administrator's, so that the desktop asks for the password.
/// It is not meant to be typed.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InstallCoreOptions {
    /// The core to replace: `verge-mihomo` or `verge-mihomo-alpha`.
    pub core: String,
    /// The file the core is to become.
    pub file: PathBuf,
    /// The SHA-256 of that file, as 64 hexadecimal characters.
    pub sha256: String,
    /// Whether the privileged service is to take the core as its approved copy.
    pub approved: bool,
    /// With `approved`: the group of the user who asked.
    pub gid: Option<u32>,
}

/// How long a smoke run has to finish unless `--exit-after` says otherwise.
const SMOKE_TIMEOUT: Duration = Duration::from_secs(30);

const USAGE: &str = "\
Usage: clash-kde [OPTION]...

  --data-dir DIR              store data and config under DIR (isolated run)
  --no-core                   do not launch the proxy core sidecar
  --mock-mihomo               use an in-process mock mihomo API instead of the core
  --smoke                     run the headless self-test and exit
  --screenshot-dir DIR        where a smoke run writes its files
  --smoke-lang LANG           language a smoke run leaves the UI in (e.g. zh)
  --exit-after SECONDS        fail a smoke run that has not finished by then
  --notify SUMMARY BODY       show one desktop notification and exit
  --install-core CORE --file FILE --sha256 DIGEST [--approved --gid N]
                              put a new core beside the application: the application's
                              own, started through pkexec for an upgrade of the core
  -h, --help                  show this help

Without options the application window opens.";

/// The usage text.
pub fn usage() -> &'static str {
    USAGE
}

/// Parses the arguments after the program name.
pub fn parse<I: IntoIterator<Item = OsString>>(args: I) -> Result<Command, String> {
    let mut smoke = false;
    let mut no_core = false;
    let mut mock_mihomo = false;
    let mut data_dir = None;
    let mut deep_link = None;
    let mut smoke_language = None;
    let mut notify = None;
    let mut screenshot_dir = None;
    let mut timeout = SMOKE_TIMEOUT;
    let mut install_core = None;

    let mut args = args.into_iter();
    while let Some(argument) = args.next() {
        let Some(argument) = argument.to_str() else {
            return Err("arguments must be valid UTF-8".to_owned());
        };
        match argument {
            "-h" | "--help" => return Ok(Command::Help),
            "--smoke" => smoke = true,
            "--smoke-lang" => {
                smoke_language = Some(next(&mut args, argument)?);
            }
            "--no-core" => no_core = true,
            "--mock-mihomo" => mock_mihomo = true,
            "--data-dir" => {
                data_dir = Some(PathBuf::from(next(&mut args, argument)?));
            }
            "--screenshot-dir" => {
                screenshot_dir = Some(PathBuf::from(next(&mut args, argument)?));
            }
            "--exit-after" => {
                let value = next(&mut args, argument)?;
                timeout = Duration::from_secs_f64(seconds(&value, argument)?);
            }
            "--notify" => {
                let summary = next(&mut args, argument)?;
                let body = next(&mut args, argument)?;
                notify = Some(Notice { summary, body });
            }
            "--install-core" => {
                if install_core.is_some() {
                    return Err("--install-core is given twice".to_owned());
                }
                install_core = Some(InstallCoreOptions {
                    core: next(&mut args, argument)?,
                    file: PathBuf::new(),
                    sha256: String::new(),
                    approved: false,
                    gid: None,
                });
            }
            "--file" => {
                let file = next(&mut args, argument)?;
                install_options(&mut install_core, argument)?.file = PathBuf::from(file);
            }
            "--sha256" => {
                let digest = next(&mut args, argument)?;
                install_options(&mut install_core, argument)?.sha256 = digest;
            }
            "--approved" => {
                install_options(&mut install_core, argument)?.approved = true;
            }
            "--gid" => {
                let value = next(&mut args, argument)?;
                let gid = value
                    .parse()
                    .map_err(|_| format!("{argument} expects a number, got {value:?}"))?;
                install_options(&mut install_core, argument)?.gid = Some(gid);
            }
            other if other.starts_with("clash://") || other.starts_with("clash-verge://") => {
                deep_link = Some(other.to_owned());
            }
            other => return Err(format!("unknown argument {other:?}")),
        }
    }

    // The privileged step has the command line to itself: it runs as the administrator, with
    // nothing of an ordinary run.
    if let Some(install) = install_core {
        let ordinary = smoke
            || notify.is_some()
            || no_core
            || mock_mihomo
            || data_dir.is_some()
            || deep_link.is_some()
            || smoke_language.is_some()
            || screenshot_dir.is_some()
            || timeout != SMOKE_TIMEOUT;
        if ordinary {
            return Err("--install-core cannot be combined with other options".to_owned());
        }
        if install.file.as_os_str().is_empty() {
            return Err("--install-core needs --file FILE".to_owned());
        }
        if install.sha256.is_empty() {
            return Err("--install-core needs --sha256 DIGEST".to_owned());
        }
        match (install.approved, install.gid) {
            (true, None) => return Err("--approved needs --gid, the group of the user who asked".to_owned()),
            (false, Some(_)) => return Err("--gid is only used with --approved".to_owned()),
            (_, _) => {}
        }
        return Ok(Command::InstallCore(install));
    }

    if let Some(notice) = notify {
        if smoke {
            return Err("--notify and --smoke cannot be combined".to_owned());
        }
        if screenshot_dir.is_some() {
            return Err("--screenshot-dir is only used with --smoke".to_owned());
        }
        return Ok(Command::Notify(notice));
    }
    if smoke {
        let output_dir = screenshot_dir.ok_or("--smoke needs --screenshot-dir DIR")?;
        return Ok(Command::Smoke(SmokeOptions {
            output_dir,
            data_dir,
            timeout,
            language: smoke_language,
        }));
    }
    if smoke_language.is_some() {
        return Err("--smoke-lang is only used with --smoke".to_owned());
    }
    match screenshot_dir {
        Some(_) => Err("--screenshot-dir is only used with --smoke".to_owned()),
        None => Ok(Command::Run(RunOptions {
            data_dir,
            no_core,
            mock_mihomo,
            deep_link,
        })),
    }
}

/// The options of the privileged step that `flag` belongs to, when it was asked for.
fn install_options<'a>(
    options: &'a mut Option<InstallCoreOptions>,
    flag: &str,
) -> Result<&'a mut InstallCoreOptions, String> {
    options
        .as_mut()
        .ok_or_else(|| format!("{flag} is only used with --install-core"))
}

fn seconds(value: &str, flag: &str) -> Result<f64, String> {
    let seconds: f64 = value
        .parse()
        .map_err(|_| format!("{flag} expects a number of seconds, got {value:?}"))?;
    if !seconds.is_finite() || seconds <= 0.0 {
        return Err(format!("{flag} expects a positive number of seconds"));
    }
    Ok(seconds)
}

fn next<I: Iterator<Item = OsString>>(args: &mut I, flag: &str) -> Result<String, String> {
    args.next()
        .and_then(|value| value.into_string().ok())
        .ok_or_else(|| format!("{flag} needs a value"))
}

#[cfg(test)]
mod tests {
    use super::{Command, RunOptions, SmokeOptions, parse};
    use kde_platform::notifier::Notice;
    use std::ffi::OsString;
    use std::path::Path;
    use std::time::Duration;

    fn parse_arguments(arguments: &[&str]) -> Result<Command, String> {
        parse(arguments.iter().map(OsString::from))
    }

    #[test]
    fn no_arguments_means_a_normal_run() {
        assert_eq!(parse_arguments(&[]), Ok(Command::Run(RunOptions::default())));
    }

    #[test]
    fn normal_run_accepts_data_dir_and_no_core() {
        assert_eq!(
            parse_arguments(&[
                "--data-dir",
                "/tmp/iso",
                "--no-core",
                "--mock-mihomo",
                "clash://install-config?url=https://example.com/sub"
            ]),
            Ok(Command::Run(RunOptions {
                data_dir: Some(Path::new("/tmp/iso").to_path_buf()),
                no_core: true,
                mock_mihomo: true,
                deep_link: Some("clash://install-config?url=https://example.com/sub".to_owned()),
            }))
        );
    }

    #[test]
    fn a_smoke_run_needs_an_output_directory() {
        assert_eq!(
            parse_arguments(&["--smoke"]),
            Err("--smoke needs --screenshot-dir DIR".to_owned())
        );
    }

    /// The options of the smoke run that `arguments` describe.
    fn smoke_options(arguments: &[&str]) -> SmokeOptions {
        match parse_arguments(arguments) {
            Ok(Command::Smoke(options)) => Some(options),
            _ => None,
        }
        .expect("the arguments describe a smoke run")
    }

    /// The notification that `arguments` describe.
    fn notification(arguments: &[&str]) -> Notice {
        match parse_arguments(arguments) {
            Ok(Command::Notify(notice)) => Some(notice),
            _ => None,
        }
        .expect("the arguments describe a notification")
    }

    #[test]
    fn a_smoke_run_takes_its_options() {
        let options = smoke_options(&[
            "--smoke",
            "--screenshot-dir",
            "/tmp/out",
            "--data-dir",
            "/tmp/data",
            "--smoke-lang",
            "zh",
            "--exit-after",
            "2.5",
        ]);
        assert_eq!(options.output_dir, Path::new("/tmp/out"));
        assert_eq!(options.data_dir.as_deref(), Some(Path::new("/tmp/data")));
        assert_eq!(options.language.as_deref(), Some("zh"));
        assert_eq!(options.timeout, Duration::from_millis(2500));
    }

    #[test]
    fn a_smoke_language_needs_a_smoke_run() {
        assert_eq!(
            parse_arguments(&["--smoke-lang", "zh"]),
            Err("--smoke-lang is only used with --smoke".to_owned())
        );
    }

    #[test]
    fn an_exit_time_has_to_be_positive() {
        assert_eq!(
            parse_arguments(&["--exit-after", "0"]),
            Err("--exit-after expects a positive number of seconds".to_owned())
        );
    }

    #[test]
    fn notify_takes_a_summary_and_a_body() {
        let notice = notification(&["--notify", "Title", "Text"]);
        assert_eq!(notice.summary, "Title");
        assert_eq!(notice.body, "Text");
    }

    #[test]
    fn notify_takes_exactly_two_values() {
        assert_eq!(
            parse_arguments(&["--notify", "Title"]),
            Err("--notify needs a value".to_owned())
        );
    }

    #[test]
    fn modes_do_not_mix() {
        assert_eq!(
            parse_arguments(&["--notify", "a", "b", "--smoke"]),
            Err("--notify and --smoke cannot be combined".to_owned())
        );
        assert_eq!(
            parse_arguments(&["--screenshot-dir", "/tmp"]),
            Err("--screenshot-dir is only used with --smoke".to_owned())
        );
    }

    #[test]
    fn an_unknown_argument_is_an_error() {
        assert_eq!(
            parse_arguments(&["--bogus"]),
            Err("unknown argument \"--bogus\"".to_owned())
        );
    }

    #[test]
    fn the_privileged_step_of_a_core_upgrade_takes_its_options() {
        let install = |arguments: &[&str]| {
            match parse_arguments(arguments) {
                Ok(Command::InstallCore(options)) => Some(options),
                _ => None,
            }
            .expect("the arguments describe the privileged step")
        };

        let options = install(&[
            "--install-core",
            "verge-mihomo",
            "--file",
            "/waiting/verge-mihomo",
            "--sha256",
            "abc",
            "--approved",
            "--gid",
            "4242",
        ]);
        assert_eq!(options.core, "verge-mihomo");
        assert_eq!(options.file, Path::new("/waiting/verge-mihomo"));
        assert_eq!(options.sha256, "abc");
        assert!(options.approved);
        assert_eq!(options.gid, Some(4242));

        let options = install(&["--install-core", "verge-mihomo-alpha", "--file", "x", "--sha256", "d"]);
        assert_eq!(options.core, "verge-mihomo-alpha");
        assert!(!options.approved);
        assert_eq!(options.gid, None);
    }

    #[test]
    fn the_privileged_step_refuses_what_it_cannot_work_with() {
        let step: &[&str] = &["--install-core", "verge-mihomo", "--file", "x", "--sha256", "abc"];
        for (arguments, said) in [
            (
                vec!["--install-core", "verge-mihomo", "--sha256", "abc"],
                "--install-core needs --file FILE",
            ),
            (
                vec!["--install-core", "verge-mihomo", "--file", "x"],
                "--install-core needs --sha256 DIGEST",
            ),
            (
                [step, &["--approved"]].concat(),
                "--approved needs --gid, the group of the user who asked",
            ),
            ([step, &["--gid", "7"]].concat(), "--gid is only used with --approved"),
            (
                [step, &["--approved", "--gid", "seven"]].concat(),
                "--gid expects a number, got \"seven\"",
            ),
            ([step, step].concat(), "--install-core is given twice"),
            (vec!["--file", "x"], "--file is only used with --install-core"),
            (vec!["--sha256", "abc"], "--sha256 is only used with --install-core"),
            (vec!["--approved"], "--approved is only used with --install-core"),
            (vec!["--gid", "7"], "--gid is only used with --install-core"),
        ] {
            assert_eq!(parse_arguments(&arguments), Err(said.to_owned()));
        }

        // An ordinary run has nothing to do with it.
        let not_together = "--install-core cannot be combined with other options";
        for other in [
            vec!["--smoke"],
            vec!["--no-core"],
            vec!["--mock-mihomo"],
            vec!["--data-dir", "/tmp/elsewhere"],
            vec!["--notify", "a", "b"],
            vec!["--exit-after", "40"],
        ] {
            assert_eq!(
                parse_arguments(&[step, other.as_slice()].concat()),
                Err(not_together.to_owned())
            );
        }
    }
}
