//! In-app mihomo core upgrade.
//!
//! The core replaces itself by truncating its own running executable in place, which macOS
//! kills under Hardened Runtime and which leaves a 0-byte core behind when interrupted
//! (clash-verge-rev#6834). Verge downloads the release itself instead, stages a verified
//! copy beside the managed core and renames it into place: `rename` never touches the inode
//! the running core is executing from, so no page validation can fail.
//!
//! A package puts the core in a folder that belongs to the administrator, which the application
//! cannot write. The new core then waits in a folder of the application's own, and one privileged
//! step puts it in place: the application's own binary, started through `pkexec`, so that the
//! desktop asks for the administrator's password. In Service mode that step hands the core to the
//! service's installer as well, which keeps it to one question.
// Ported from Clash Verge Rev, `src-tauri/src/feat/core_upgrade.rs` (GPL-3.0-only).

use crate::{
    config::{Config, IVerge},
    core::{CoreManager, manager::RunningMode},
    utils::network::{NetworkManager, ProxyType},
};
use anyhow::{Context as _, Result, anyhow, bail};
use clash_verge_logging::{Type, logging};
use sha2::{Digest as _, Sha256};
use std::{
    env::current_exe,
    ffi::{OsStr, OsString},
    fs::File,
    path::{Path, PathBuf},
    process::Command,
    sync::atomic::{AtomicU64, Ordering},
};

const RELEASE_VERSION_URL: &str = "https://github.com/MetaCubeX/mihomo/releases/latest/download/version.txt";
const ALPHA_BASE_URL: &str = "https://github.com/MetaCubeX/mihomo/releases/download/Prerelease-Alpha";
const RELEASE_DOWNLOAD_URL: &str = "https://github.com/MetaCubeX/mihomo/releases/download";
const VERSION_TIMEOUT_SECS: u64 = 20;
const PACKAGE_TIMEOUT_SECS: u64 = 300;
/// Well above any real core package, low enough that a wrong response cannot exhaust memory.
const MAX_PACKAGE_BYTES: usize = 64 * 1024 * 1024;
/// Under the application's data directory: where a new core waits for the privileged step.
const ADMINISTRATOR_STAGING_FOLDER: &str = "core-upgrade";
/// The program of polkit that asks for the administrator's password and starts a program as root.
#[cfg(target_os = "linux")]
const PKEXEC: &str = "pkexec";

static STAGING_GENERATION: AtomicU64 = AtomicU64::new(0);
/// `.rollback` and `.old` are fixed paths, so two upgrades must not overlap.
static UPGRADE_LOCK: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());

#[derive(Debug, serde::Serialize)]
pub struct CoreUpgradeReport {
    /// False when the managed core was already at the latest version.
    pub upgraded: bool,
}

/// The desktop asked for the administrator's password and it was not given: the dialog was
/// dismissed, or the user is no administrator.
///
/// An error of this kind is found in a chain through `anyhow::Error::is`; the window says it in
/// words of its own.
#[derive(Debug)]
pub struct PasswordNotGiven;

impl std::fmt::Display for PasswordNotGiven {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("the administrator's password was not given, so the core was not replaced")
    }
}

impl std::error::Error for PasswordNotGiven {}

/// What the release has for the core in use: its file, the version installed and the newest one.
struct LookedUp {
    core: tristr::alias::String,
    target: PathBuf,
    installed: std::string::String,
    latest: std::string::String,
    proxy: ProxyType,
}

/// Asks the installed core and the release for their versions.
async fn look_up() -> Result<LookedUp> {
    let core = Config::verge().await.latest_arc().get_valid_clash_core();
    tracing::Span::current().record("core", tracing::field::display(&core));
    let target = managed_core_path(&core)?;

    // A core already broken by the in-place updater cannot report a version; upgrading is the repair.
    let installed = read_core_version(&target).unwrap_or_else(|error| {
        logging!(warn, Type::Core, "core upgrade: unreadable installed core: {error:#}");
        std::string::String::new()
    });

    let (proxy, latest) = resolve_latest_version(core.ends_with("-alpha")).await?;
    let span = tracing::Span::current();
    span.record("from", tracing::field::display(&installed));
    span.record("to", tracing::field::display(&latest));
    logging!(debug, Type::Core, "core upgrade: latest version resolved via {proxy:?}");
    Ok(LookedUp {
        core,
        target,
        installed,
        latest,
        proxy,
    })
}

/// Whether the release has a newer core, and which file an upgrade replaces.
#[derive(Debug, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CoreUpgradeCheck {
    /// The core an upgrade replaces: the file beside the application's executable.
    pub path: std::string::String,
    /// The version installed; empty when the core could not say.
    pub installed: std::string::String,
    /// The newest version of the release.
    pub latest: std::string::String,
    /// Whether the core installed is the newest one.
    pub up_to_date: bool,
}

/// What "Upgrade core" asks before anything else: whether the release has a newer core.
pub async fn check_core_upgrade() -> Result<CoreUpgradeCheck> {
    let _serialized = UPGRADE_LOCK.lock().await;
    let found = look_up().await?;
    Ok(CoreUpgradeCheck {
        path: found.target.to_string_lossy().into_owned(),
        up_to_date: found.installed == found.latest,
        installed: found.installed,
        latest: found.latest,
    })
}

pub async fn upgrade_core(force: bool) -> Result<CoreUpgradeReport> {
    let _serialized = UPGRADE_LOCK.lock().await;
    let found = look_up().await?;

    if !force && found.installed == found.latest {
        return Ok(CoreUpgradeReport { upgraded: false });
    }

    let package = download_package(found.proxy, found.core.ends_with("-alpha"), &found.latest).await?;

    // Decided before anything can crash: after a failed restart the mode reads NotRunning, which
    // says nothing about whether this upgrade went through the Service.
    let service_mode = matches!(*CoreManager::global().get_running_mode(), RunningMode::Service);

    match stage(
        &found.target,
        &staging_folder()?,
        &package,
        &found.latest,
        &found.installed,
    )? {
        Staged::Beside(staged) => {
            upgrade_beside(staged, &found.target, &found.core, &found.installed, service_mode).await
        }
        #[cfg(target_os = "linux")]
        Staged::Administrators(staged) => upgrade_by_administrator(&staged, &found.target, service_mode).await,
    }?;
    Ok(CoreUpgradeReport { upgraded: true })
}

/// The folder of the core is the application's own: the new core lies beside the old one and is
/// renamed over it.
async fn upgrade_beside(
    staged: StagedCore,
    target: &Path,
    core: &str,
    installed: &str,
    service_mode: bool,
) -> Result<()> {
    // A hard link keeps the previous core reachable without touching the inode the running
    // core executes from, so publishing below stays one atomic rename.
    let rollback = target.with_file_name(format!(".{core}.rollback"));
    let _ = std::fs::remove_file(&rollback);
    // Nothing to roll back to when the core we are replacing could not report a version.
    let restorable = !installed.is_empty() && std::fs::hard_link(target, &rollback).is_ok();

    let mut result = staged.publish(target);
    // The Service executes its own administrator-approved copy, never this file; hand the new
    // bytes over before the restart below asks for them, or a service-mode restart would keep
    // running the previous core while the app reports the new version. Sidecar mode runs the
    // file directly and gets no elevation prompt.
    let service_staging = if result.is_ok() && service_mode {
        result =
            crate::core::service::stage_approved_core(target).context("core replaced but not accepted by the service");
        if result.is_ok() {
            ServiceStaging::Succeeded
        } else {
            ServiceStaging::Refused
        }
    } else {
        ServiceStaging::NotAttempted
    };
    if result.is_ok() {
        result = CoreManager::global()
            .restart_core()
            .await
            .context("core replaced but failed to restart");
    }

    if let Err(error) = result {
        // Put the previous core back when its file is gone or its process is down. A failure
        // after the new core started must keep the new file instead. A service that refused the
        // new core also restores: leaving the new file would make a retry read the new version
        // and report nothing to do while the service keeps running the old core.
        let core_is_down = matches!(*CoreManager::global().get_running_mode(), RunningMode::NotRunning);
        if restorable
            && (matches!(service_staging, ServiceStaging::Refused) || core_is_down || !target.exists())
            && std::fs::rename(&rollback, target).is_ok()
        {
            logging!(warn, Type::Core, "core upgrade: rolled back to {installed:?}");
            // Only a staging that SUCCEEDED left the failing bytes in the approved copy, and only
            // then must the restore reach it too — otherwise the restart below would spawn the
            // very core that just failed. Refused or never-attempted staging left the approved
            // copy untouched, and re-staging would raise an elevation prompt for a no-op. This is
            // deliberately not gated on the current running mode, which reads NotRunning after
            // the very crash being rolled back.
            if matches!(service_staging, ServiceStaging::Succeeded)
                && let Err(stage_error) = crate::core::service::stage_approved_core(target)
            {
                logging!(
                    warn,
                    Type::Core,
                    "core upgrade: could not restore the service copy: {stage_error:#}"
                );
            }
            if core_is_down {
                let _ = CoreManager::global().restart_core().await;
            }
        }
        // Renaming one hard link over the other succeeds without consuming the name.
        let _ = std::fs::remove_file(&rollback);
        // Redundant once the rollback link exists; without one it is the only copy left.
        #[cfg(windows)]
        if restorable {
            let _ = std::fs::remove_file(target.with_extension("old"));
        }
        return Err(error);
    }
    let _ = std::fs::remove_file(&rollback);
    // The displaced core could not be deleted while it was still executing.
    #[cfg(windows)]
    let _ = std::fs::remove_file(target.with_extension("old"));

    Ok(())
}

/// The folder of the core is the administrator's: the new core waits in a folder of the
/// application's own, and the privileged step installs it, the copy for the Service included.
#[cfg(target_os = "linux")]
async fn upgrade_by_administrator(staged: &Administrators, target: &Path, service_mode: bool) -> Result<()> {
    let name = core_name(target)?;
    let mut result =
        install_as_administrator(&CoreInstall::new(name, &staged.new.path, &staged.digest, service_mode)).await;
    // The step says nothing when the password is not given: the window says it in its own words.
    if let Err(error) = &result
        && error.is::<PasswordNotGiven>()
    {
        logging!(info, Type::Core, "core upgrade: {error}");
    }
    if result.is_ok() {
        result = CoreManager::global()
            .restart_core()
            .await
            .context("core replaced but failed to restart");
    }

    if let Err(error) = &result
        // The step leaves the previous core in place when it fails, and puts it back itself when
        // the Service refuses the new one. What it could not finish, having been ended on the
        // way, is finished here.
        && let Some(previous) = &staged.previous
        && !digest_of(target).is_ok_and(|digest| digest == previous.digest)
    {
        let request = CoreInstall::new(name, &previous.file, &previous.digest, service_mode);
        match install_as_administrator(&request).await {
            Ok(()) => {
                logging!(
                    warn,
                    Type::Core,
                    "core upgrade: put the previous core back after {error:#}"
                );
                if matches!(*CoreManager::global().get_running_mode(), RunningMode::NotRunning) {
                    let _ = CoreManager::global().restart_core().await;
                }
            }
            Err(restore) => {
                logging!(
                    warn,
                    Type::Core,
                    "core upgrade: could not put the previous core back: {restore:#}"
                );
            }
        }
    }
    result
}

/// The one question for the password: `pkexec` starts this application with `--install-core` as
/// the administrator. The application already running as the administrator needs no question.
#[cfg(target_os = "linux")]
async fn install_as_administrator(request: &CoreInstall) -> Result<()> {
    let executable = current_exe().context("failed to locate the current executable")?;
    if crate::platform_info::is_admin() {
        let installer = service_installer_beside(&executable);
        let request = request.clone();
        return tokio::task::spawn_blocking(move || install_core(&executable, &installer, &request))
            .await
            .context("the privileged step did not finish")?;
    }

    let output = tokio::process::Command::new(PKEXEC)
        .arg("--disable-internal-agent")
        .arg(&executable)
        .args(request.arguments())
        .output()
        .await;
    elevated_outcome(output)
}

/// Reads what `pkexec` answered. It ends with 126 when the dialog was dismissed and with 127
/// when the user is not allowed, or when the program could not be run at all.
#[cfg(target_os = "linux")]
fn elevated_outcome(output: std::io::Result<std::process::Output>) -> Result<()> {
    let output = output.context("could not ask for the administrator's password: pkexec could not be started")?;
    if output.status.success() {
        return Ok(());
    }
    let stderr = String::from_utf8_lossy(&output.stderr);
    let last = last_line(&stderr).map_or_else(String::new, |line| format!(": {line}"));
    match output.status.code() {
        Some(126 | 127) if !stderr.contains("error while loading shared libraries") => {
            Err(anyhow::Error::new(PasswordNotGiven))
        }
        Some(code) => bail!("the privileged step ended with {code}{last}"),
        None => bail!("the privileged step was ended by a signal{last}"),
    }
}

/// The last line that says something.
fn last_line(text: &str) -> Option<&str> {
    text.lines().map(str::trim).rev().find(|line| !line.is_empty())
}

/// Whether this upgrade handed bytes to the Service's approved core directory.
///
/// Three states matter, not two: a staging that never ran (publish failed, or sidecar mode) left
/// the approved copy alone just like a refused one, but only a SUCCEEDED staging obliges the
/// rollback path to restore that copy as well. A user who upgrades in sidecar mode and later
/// switches to service mode runs the previously approved core until the next elevated
/// (re)install or upgrade; the Service logs that drift on every spawn.
#[derive(Clone, Copy)]
enum ServiceStaging {
    NotAttempted,
    Succeeded,
    Refused,
}

/// The sidecar next to the app executable. On macOS development builds the Service runs a
/// staged copy of this file, so writing here is what makes an upgrade survive the next start.
fn managed_core_path(core: &str) -> Result<PathBuf> {
    let extension = if cfg!(windows) { ".exe" } else { "" };
    let path = current_exe()
        .context("failed to locate the current executable")?
        .with_file_name(format!("{core}{extension}"));
    Ok(path)
}

/// Pins the package to the resolved version, so a release moving on mid-upgrade cannot 404.
fn package_url(alpha: bool, version: &str) -> Result<std::string::String> {
    let asset = asset_base_name(alpha)?;
    let extension = if cfg!(windows) { "zip" } else { "gz" };
    Ok(if alpha {
        format!("{ALPHA_BASE_URL}/{asset}-{version}.{extension}")
    } else {
        format!("{RELEASE_DOWNLOAD_URL}/{version}/{asset}-{version}.{extension}")
    })
}

/// Mirrors the asset map in `scripts/prebuild.mjs` so an upgrade keeps the build variant
/// the bundled sidecar was taken from.
fn asset_base_name(alpha: bool) -> Result<&'static str> {
    let arch = std::env::consts::ARCH;
    let unsupported = || anyhow!("no mihomo release asset for {}-{arch}", std::env::consts::OS);

    let name = if cfg!(target_os = "windows") {
        match arch {
            "x86_64" => "mihomo-windows-amd64-v2",
            "x86" => "mihomo-windows-386",
            "aarch64" => "mihomo-windows-arm64",
            _ => return Err(unsupported()),
        }
    } else if cfg!(target_os = "macos") {
        match arch {
            "x86_64" if alpha => "mihomo-darwin-amd64-v1-go122",
            "x86_64" => "mihomo-darwin-amd64-v2-go122",
            "aarch64" => "mihomo-darwin-arm64-go122",
            _ => return Err(unsupported()),
        }
    } else {
        match arch {
            "x86_64" => "mihomo-linux-amd64-v2",
            "x86" => "mihomo-linux-386",
            "aarch64" => "mihomo-linux-arm64",
            "arm" => "mihomo-linux-armv7",
            "riscv64" => "mihomo-linux-riscv64",
            "loongarch64" => "mihomo-linux-loong64",
            _ => return Err(unsupported()),
        }
    };
    Ok(name)
}

/// Returns the proxy that reached GitHub so the package download reuses it.
#[tracing::instrument(skip_all, level = "debug", fields(alpha))]
async fn resolve_latest_version(alpha: bool) -> Result<(ProxyType, std::string::String)> {
    let url = if alpha {
        format!("{ALPHA_BASE_URL}/version.txt")
    } else {
        RELEASE_VERSION_URL.to_owned()
    };
    let mut last_error = None;

    for proxy in [ProxyType::Localhost, ProxyType::System, ProxyType::None] {
        let attempt = NetworkManager::new()
            .get(&url, proxy, Some(VERSION_TIMEOUT_SECS), None, false)
            .await;

        match attempt {
            Ok(response) if response.status().is_success() => {
                // An error page answered with 200 must not become a version, nor reach the URL.
                let version = response.text().trim().to_owned();
                if !is_usable_version(&version) {
                    logging!(
                        warn,
                        Type::Core,
                        "core upgrade: {url} returned an unusable version: {version:?}"
                    );
                    last_error = Some(anyhow!("{url} returned an unusable version"));
                    continue;
                }
                return Ok((proxy, version));
            }
            Ok(response) => {
                logging!(
                    debug,
                    Type::Core,
                    "core upgrade: version probe via {proxy:?}: status {}",
                    response.status()
                );
                last_error = Some(anyhow!("{url} returned status {}", response.status()));
            }
            Err(error) => {
                logging!(
                    debug,
                    Type::Core,
                    "core upgrade: version probe via {proxy:?} failed: {error:#}"
                );
                last_error = Some(error.context(format!("{proxy:?} could not reach {url}")));
            }
        }
    }

    Err(last_error.unwrap_or_else(|| anyhow!("failed to read the latest core version from {url}")))
}

/// Keeps error pages, and anything that could steer the package URL, out of the version.
fn is_usable_version(version: &str) -> bool {
    version.starts_with(|c: char| c.is_ascii_alphanumeric())
        && version.len() <= 64
        && version
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_'))
}

async fn download_package(proxy: ProxyType, alpha: bool, version: &str) -> Result<Vec<u8>> {
    let url = package_url(alpha, version)?;
    logging!(info, Type::Core, "core upgrade: downloading {url}");

    NetworkManager::new()
        .get_bytes(&url, proxy, Some(PACKAGE_TIMEOUT_SECS), MAX_PACKAGE_BYTES)
        .await
        .with_context(|| format!("failed to download {url}"))
}

/// A staged core that is removed unless publishing renamed it away.
struct StagedCore {
    path: PathBuf,
}

impl Drop for StagedCore {
    fn drop(&mut self) {
        match std::fs::remove_file(&self.path) {
            Ok(()) => {}
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {}
            Err(error) => logging!(
                warn,
                Type::Core,
                "core upgrade: failed to clean {}: {error}",
                self.path.display()
            ),
        }
    }
}

/// Where the new core waits for its place.
enum Staged {
    /// The folder is the application's own: beside the old core.
    Beside(StagedCore),
    /// The folder is the administrator's: in a folder of the application's own, for the
    /// privileged step.
    #[cfg(target_os = "linux")]
    Administrators(Administrators),
}

/// Unpacks, permits and runs the new core before it is allowed anywhere near the live path, so
/// a bad download can never replace a working core. It waits beside the installed core when that
/// folder can be written; when only the administrator can, it waits in `elsewhere`, a folder of
/// the application's own, for the privileged step.
#[cfg_attr(not(target_os = "linux"), allow(unused_variables))]
fn stage(target: &Path, elsewhere: &Path, package: &[u8], version: &str, installed: &str) -> Result<Staged> {
    let directory = target
        .parent()
        .with_context(|| format!("the managed core has no parent directory: {}", target.display()))?;
    let core_name = core_name(target)?;

    let (path, file) = match create_staging_file(directory, OsStr::new(core_name)) {
        Ok(created) => created,
        Err(error) if is_permission_denied(&error) => {
            #[cfg(target_os = "linux")]
            return stage_for_administrator(elsewhere, target, package, version, installed);
            #[cfg(not(target_os = "linux"))]
            return Err(error);
        }
        Err(error) => return Err(error),
    };
    fill(StagedCore { path }, file, package, version).map(Staged::Beside)
}

/// Writes the package into the waiting file and runs what it says it is.
fn fill(staged: StagedCore, mut file: File, package: &[u8], version: &str) -> Result<StagedCore> {
    unpack(package, &mut file).with_context(|| format!("failed to unpack the core package for {version}"))?;

    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;

        let mut permissions = file
            .metadata()
            .with_context(|| format!("failed to inspect {}", staged.path.display()))?
            .permissions();
        permissions.set_mode(0o755);
        file.set_permissions(permissions)
            .with_context(|| format!("failed to make {} executable", staged.path.display()))?;
    }

    file.sync_all()
        .with_context(|| format!("failed to flush {}", staged.path.display()))?;
    drop(file);

    let staged_version = read_staged_version(&staged.path).context("the staged core is not runnable")?;
    if staged_version != version {
        bail!("the staged core reports {staged_version}, expected {version}");
    }

    Ok(staged)
}

/// Asks the waiting core its version, and asks again when it is busy for a moment: a process the
/// application starts at the same time inherits the file, still open as it was for the writing,
/// until that process starts its own program, and a file held so cannot be run.
fn read_staged_version(path: &Path) -> Result<std::string::String> {
    use clash_verge_task::retry::{RetryError, RetryPolicy, retry_sync};

    retry_sync(
        RetryPolicy::fixed(
            std::num::NonZeroUsize::MIN.saturating_add(4),
            std::time::Duration::from_millis(100),
        ),
        |_| match read_core_version(path) {
            Ok(version) => Ok(version),
            Err(error) if is_busy_for_a_moment(&error) => Err(RetryError::Retry(error)),
            Err(error) => Err(RetryError::Stop(error)),
        },
    )
}

/// Whether a file could not be run because it was open for writing somewhere: `ETXTBSY`.
fn is_busy_for_a_moment(error: &anyhow::Error) -> bool {
    #[cfg(not(unix))]
    {
        let _ = error;
        false
    }
    #[cfg(unix)]
    {
        error
            .chain()
            .filter_map(|cause| cause.downcast_ref::<std::io::Error>())
            .any(|io| io.raw_os_error() == Some(libc::ETXTBSY))
    }
}

fn core_name(target: &Path) -> Result<&str> {
    target
        .file_name()
        .and_then(OsStr::to_str)
        .with_context(|| format!("the managed core has no file name: {}", target.display()))
}

/// Whether an error comes from a file the application may not write.
fn is_permission_denied(error: &anyhow::Error) -> bool {
    error.chain().any(|cause| {
        cause
            .downcast_ref::<std::io::Error>()
            .is_some_and(|io| io.kind() == std::io::ErrorKind::PermissionDenied)
    })
}

/// A new core that waits in a folder of the application's own, because the folder of the
/// installed core is the administrator's. The folder is removed when this is dropped.
#[cfg(target_os = "linux")]
struct Administrators {
    folder: PathBuf,
    /// The new core, checked.
    new: StagedCore,
    /// Its SHA-256, which the privileged step holds its copy against.
    digest: String,
    /// What the installed core was, when it reported a version: a copy and its digest.
    previous: Option<Previous>,
}

#[cfg(target_os = "linux")]
struct Previous {
    file: PathBuf,
    digest: String,
}

#[cfg(target_os = "linux")]
impl Drop for Administrators {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.folder);
    }
}

/// The folder of the application's own where a new core waits when the folder of the installed
/// one is the administrator's.
fn staging_folder() -> Result<PathBuf> {
    Ok(crate::utils::dirs::app_home_dir()?.join(ADMINISTRATOR_STAGING_FOLDER))
}

#[cfg(target_os = "linux")]
fn stage_for_administrator(
    folder: &Path,
    target: &Path,
    package: &[u8],
    version: &str,
    installed: &str,
) -> Result<Staged> {
    use std::os::unix::fs::DirBuilderExt as _;

    // What a run that ended on the way left there.
    let _ = std::fs::remove_dir_all(folder);
    // The waiting files are the application's own alone.
    let mut builder = std::fs::DirBuilder::new();
    builder.mode(0o700);
    builder
        .create(folder)
        .with_context(|| format!("failed to create the folder {}", folder.display()))?;
    let staged = stage_in(folder, target, package, version, installed);
    if staged.is_err() {
        let _ = std::fs::remove_dir_all(folder);
    }
    staged.map(Staged::Administrators)
}

#[cfg(target_os = "linux")]
fn stage_in(folder: &Path, target: &Path, package: &[u8], version: &str, installed: &str) -> Result<Administrators> {
    let (path, file) = create_staging_file(folder, OsStr::new(core_name(target)?))?;
    let new = fill(StagedCore { path }, file, package, version)?;
    let digest = digest_of(&new.path)?;
    let previous = previous_copy(folder, target, installed);
    Ok(Administrators {
        folder: folder.to_path_buf(),
        new,
        digest,
        previous,
    })
}

/// A copy of the installed core, for the way back: none when it reported no version or could not
/// be read, as nothing can be put back then.
#[cfg(target_os = "linux")]
fn previous_copy(folder: &Path, target: &Path, installed: &str) -> Option<Previous> {
    if installed.is_empty() {
        return None;
    }
    let file = folder.join(format!("{}.previous", core_name(target).ok()?));
    std::fs::copy(target, &file).ok()?;
    let digest = digest_of(&file).ok()?;
    Some(Previous { file, digest })
}

fn create_staging_file(directory: &Path, core_name: &OsStr) -> Result<(PathBuf, File)> {
    use clash_verge_task::retry::{RetryError, RetryPolicy, retry_sync};
    retry_sync(
        RetryPolicy::fixed(
            std::num::NonZeroUsize::MIN.saturating_add(31),
            std::time::Duration::ZERO,
        ),
        |_| {
            let generation = STAGING_GENERATION.fetch_add(1, Ordering::Relaxed);
            let path = directory.join(format!(
                ".{}.{}.{generation}.tmp",
                core_name.to_string_lossy(),
                std::process::id()
            ));

            match File::options().write(true).create_new(true).open(&path) {
                Ok(file) => Ok((path, file)),
                Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => Err(RetryError::Retry(
                    anyhow::anyhow!("failed to create a unique staging file in {}", directory.display()),
                )),
                Err(error) => Err(RetryError::Stop(
                    anyhow::Error::from(error).context(format!("failed to create {}", path.display())),
                )),
            }
        },
    )
}

#[cfg(windows)]
fn unpack(package: &[u8], out: &mut File) -> Result<()> {
    let mut archive = zip::ZipArchive::new(std::io::Cursor::new(package)).context("invalid core archive")?;
    let mut entry = archive.by_index(0).context("the core archive is empty")?;
    std::io::copy(&mut entry, out).context("failed to extract the core")?;
    Ok(())
}

#[cfg(not(windows))]
fn unpack(package: &[u8], out: &mut File) -> Result<()> {
    let mut decoder = flate2::read::GzDecoder::new(package);
    std::io::copy(&mut decoder, out).context("failed to decompress the core")?;
    Ok(())
}

impl StagedCore {
    #[cfg(not(windows))]
    fn publish(self, target: &Path) -> Result<()> {
        std::fs::rename(&self.path, target)
            .with_context(|| format!("failed to publish the core to {}", target.display()))
    }

    #[cfg(windows)]
    fn publish(self, target: &Path) -> Result<()> {
        if std::fs::rename(&self.path, target).is_ok() {
            return Ok(());
        }

        // A running executable cannot be replaced on Windows, but it can be moved aside.
        let displaced = target.with_extension("old");
        let _ = std::fs::remove_file(&displaced);
        std::fs::rename(target, &displaced)
            .with_context(|| format!("failed to move the running core aside from {}", target.display()))?;

        if let Err(error) = std::fs::rename(&self.path, target) {
            // Say where the old core went when it cannot be put back either.
            return match std::fs::rename(&displaced, target) {
                Ok(()) => Err(error).with_context(|| format!("failed to publish the core to {}", target.display())),
                Err(restore) => Err(error).with_context(|| {
                    format!(
                        "failed to publish the core to {} and to restore it from {}: {restore}",
                        target.display(),
                        displaced.display()
                    )
                }),
            };
        }

        let _ = std::fs::remove_file(&displaced);
        Ok(())
    }
}

/// Keeps the `-v` probe and codesign from flashing a console window.
#[cfg(windows)]
fn new_command(program: impl AsRef<OsStr>) -> Command {
    use std::os::windows::process::CommandExt as _;

    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    let mut command = Command::new(program);
    command.creation_flags(CREATE_NO_WINDOW);
    command
}

#[cfg(not(windows))]
fn new_command(program: impl AsRef<OsStr>) -> Command {
    Command::new(program)
}

/// Parses the version out of `Mihomo Meta v1.19.30 darwin arm64 with go1.22.12 ...`.
fn read_core_version(path: &Path) -> Result<std::string::String> {
    let output = new_command(path)
        .arg("-v")
        .output()
        .with_context(|| format!("failed to run {} -v", path.display()))?;

    if !output.status.success() {
        bail!("{} -v exited with {}", path.display(), output.status);
    }

    let stdout = String::from_utf8_lossy(&output.stdout);
    stdout
        .split_whitespace()
        .nth(2)
        .map(str::to_owned)
        .with_context(|| format!("unexpected version output from {}: {stdout}", path.display()))
}

/// What the privileged step is asked to do; see [`install_core`].
#[derive(Clone, Debug)]
pub struct CoreInstall {
    /// `verge-mihomo` or `verge-mihomo-alpha`.
    pub name: String,
    /// The file the core is to become: an ordinary file.
    pub file: PathBuf,
    /// Its SHA-256, as 64 hexadecimal characters.
    pub digest: String,
    /// Whether the privileged service is to take it as its approved copy.
    pub approved: bool,
    /// The group of the user who asked, for the service's installer.
    pub gid: u32,
}

impl CoreInstall {
    fn new(name: &str, file: impl Into<PathBuf>, digest: impl Into<String>, approved: bool) -> Self {
        Self {
            name: name.to_owned(),
            file: file.into(),
            digest: digest.into(),
            approved,
            gid: crate::platform_info::current_gid(),
        }
    }

    /// The arguments of `--install-core`, as `pkexec` is given them for this application.
    fn arguments(&self) -> Vec<OsString> {
        let mut arguments: Vec<OsString> = [
            "--install-core",
            self.name.as_str(),
            "--file",
            self.file.to_string_lossy().as_ref(),
            "--sha256",
            self.digest.as_str(),
        ]
        .into_iter()
        .map(OsString::from)
        .collect();
        if self.approved {
            arguments.extend(["--approved", "--gid", &self.gid.to_string()].map(OsString::from));
        }
        arguments
    }
}

/// The installer of the privileged service, which lies beside the application as the service's
/// other tools do (`core::service::invoke_service_install`).
#[must_use]
pub fn service_installer_beside(executable: &Path) -> PathBuf {
    executable.with_file_name(format!("clash-verge-service-install{}", std::env::consts::EXE_SUFFIX))
}

/// Puts the core `request.name` beside `executable`, as the bytes of `request.file` checked
/// against `request.digest`; with `request.approved`, hands it to the privileged service's
/// installer `installer` for its approved copy.
///
/// This is what `--install-core` does, as the administrator: nothing it is told is trusted. The
/// name has to be one of the application's cores and the file an ordinary one; what gets installed
/// is a copy whose digest is taken after the copy was made, so that a file swapped on the way is
/// refused. The previous core stays reachable until the installer has taken the new one, and is
/// put back when it has not. Nothing is left beside the cores.
pub fn install_core(executable: &Path, installer: &Path, request: &CoreInstall) -> Result<()> {
    if !IVerge::VALID_CLASH_CORES.contains(&request.name.as_str()) {
        bail!("{} is not a core of the application", request.name);
    }
    let directory = executable
        .parent()
        .with_context(|| format!("{} has no folder", executable.display()))?;
    let target = directory.join(&request.name);
    let copy = directory.join(format!(".{}.{}.installing", request.name, std::process::id()));

    if !request.approved {
        return copy_verified(&request.file, &copy, &request.digest, &target);
    }

    // A hard link keeps the previous core reachable without touching the inode the running core
    // executes from.
    let rollback = directory.join(format!(".{}.rollback", request.name));
    let _ = std::fs::remove_file(&rollback);
    let restorable = match std::fs::symlink_metadata(&target) {
        Ok(_) => {
            std::fs::hard_link(&target, &rollback)
                .with_context(|| format!("failed to keep a link to the previous core {}", target.display()))?;
            true
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => false,
        Err(error) => {
            return Err(anyhow::Error::new(error).context(format!("failed to inspect {}", target.display())));
        }
    };

    match copy_verified(&request.file, &copy, &request.digest, &target)
        .and_then(|()| approve(installer, &target, &request.digest, request.gid))
    {
        Ok(()) => {
            let _ = std::fs::remove_file(&rollback);
            Ok(())
        }
        Err(error) => {
            if restorable && let Err(restore) = std::fs::rename(&rollback, &target) {
                return Err(error.context(format!("the previous core could not be put back: {restore}")));
            }
            let _ = std::fs::remove_file(&rollback);
            Err(error)
        }
    }
}

/// Copies `source` next to `target`, checks the copy against `digest`, and only then renames it
/// over `target`. Says nothing to the log: this runs as the administrator, who is to write the
/// core and nothing else.
fn copy_verified(source: &Path, copy: &Path, digest: &str, target: &Path) -> Result<()> {
    check_digest(digest)?;
    let copied = copy_checked(source, copy, digest);
    if copied.is_err() {
        let _ = std::fs::remove_file(copy);
    }
    copied?;
    std::fs::rename(copy, target)
        .with_context(|| format!("failed to put the new core in the place of {}", target.display()))?;
    // So that a power loss leaves either the old core or the new one, never neither.
    if let Some(folder) = target.parent()
        && let Ok(folder) = File::open(folder)
    {
        let _ = folder.sync_all();
    }
    Ok(())
}

/// Makes `copy` the bytes of `source`, checked against `digest`.
fn copy_checked(source: &Path, copy: &Path, digest: &str) -> Result<()> {
    // An ordinary file only, opened without following a link: the administrator reads what was
    // looked at.
    let mut options = File::options();
    options.read(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt as _;
        options.custom_flags(libc::O_NOFOLLOW);
    }
    let mut input = options
        .open(source)
        .with_context(|| format!("failed to open the waiting core {}", source.display()))?;
    if !input.metadata()?.is_file() {
        bail!("the waiting core {} is not an ordinary file", source.display());
    }

    let _ = std::fs::remove_file(copy);
    let mut output = File::options()
        .write(true)
        .create_new(true)
        .open(copy)
        .with_context(|| format!("failed to create {}", copy.display()))?;
    std::io::copy(&mut input, &mut output).with_context(|| format!("failed to fill {}", copy.display()))?;
    // As the packaged core is: the administrator's, and executable by everyone.
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt as _;
        output.set_permissions(std::fs::Permissions::from_mode(0o755))?;
    }
    output.sync_all()?;
    drop(output);

    if digest_of(copy)? != digest {
        bail!(
            "the waiting core {} is not what was checked: it changed on the way",
            source.display()
        );
    }
    Ok(())
}

/// Hands the new core to the privileged service's installer: the call the service library makes
/// itself when it already runs as the administrator
/// (`clash_verge_service_ipc::management::elevate`).
fn approve(installer: &Path, target: &Path, digest: &str, gid: u32) -> Result<()> {
    let output = Command::new(installer)
        .arg("--install-core")
        .arg(target)
        .arg("--sha256")
        .arg(digest)
        .env("CLASH_VERGE_SERVICE_GID", gid.to_string())
        .output()
        .with_context(|| format!("could not start {}", installer.display()))?;
    if output.status.success() {
        return Ok(());
    }
    let stderr = String::from_utf8_lossy(&output.stderr);
    match last_line(&stderr) {
        Some(reason) => bail!("the service did not take the new core: {reason}"),
        None => bail!(
            "the service did not take the new core: {} ended with {}",
            installer.display(),
            output.status
        ),
    }
}

/// The SHA-256 of a file, as 64 hexadecimal characters.
fn digest_of(path: &Path) -> Result<String> {
    use std::io::Read as _;

    let mut file = File::open(path).with_context(|| format!("failed to read {}", path.display()))?;
    let mut digest = Sha256::new();
    let mut buffer = [0u8; 16 * 1024];
    loop {
        let read = file.read(&mut buffer)?;
        if read == 0 {
            break;
        }
        digest.update(&buffer[..read]);
    }
    Ok(crate::utils::help::hex_encode(&digest.finalize()))
}

/// Says whether `digest` is written as the step takes it: 64 hexadecimal characters.
fn check_digest(digest: &str) -> Result<()> {
    if digest.len() != 64 || !digest.bytes().all(|byte| byte.is_ascii_hexdigit()) {
        bail!("the digest is not 64 hexadecimal characters");
    }
    Ok(())
}

#[cfg(test)]
// A test stops at the first thing that is not as it expected.
#[allow(clippy::expect_used, clippy::panic)]
mod tests {
    use super::{
        ALPHA_BASE_URL, CoreInstall, PasswordNotGiven, RELEASE_DOWNLOAD_URL, RELEASE_VERSION_URL, Staged,
        create_staging_file, install_core, is_permission_denied, is_usable_version, package_url, read_core_version,
        service_installer_beside, stage,
    };
    use std::ffi::OsStr;
    use std::fs::{File, Permissions};
    use std::os::unix::fs::PermissionsExt as _;
    use std::path::{Path, PathBuf};
    use tempfile::TempDir;

    // ---- Stand-ins ----

    /// A core that says `version` when it is asked, as the real one is asked.
    fn core(version: &str) -> Vec<u8> {
        format!("#!/bin/sh\necho \"Mihomo Meta {version} linux amd64 with go1.1\"\n").into_bytes()
    }

    /// The package the release would give for these bytes.
    fn package(bytes: &[u8]) -> Vec<u8> {
        use std::io::Write as _;

        let mut encoder = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::fast());
        encoder.write_all(bytes).expect("the package takes the bytes");
        encoder.finish().expect("the package is finished")
    }

    /// A folder as a package has it: the application, and the core beside it.
    fn tree(old: &[u8]) -> (TempDir, PathBuf, PathBuf) {
        let folder = TempDir::new().expect("a folder of its own");
        let executable = folder.path().join("clash-kde");
        std::fs::write(&executable, b"the application").expect("the application is written");
        let target = folder.path().join("verge-mihomo");
        write_executable(&target, old);
        (folder, executable, target)
    }

    /// The file where a new core waits, in a folder of its own.
    fn waiting(bytes: &[u8]) -> (TempDir, PathBuf) {
        let folder = TempDir::new().expect("a folder of its own");
        let file = folder.path().join(".verge-mihomo.9.1001.0.tmp");
        write_executable(&file, bytes);
        (folder, file)
    }

    fn write_executable(path: &Path, bytes: &[u8]) {
        std::fs::write(path, bytes).expect("the file is written");
        std::fs::set_permissions(path, Permissions::from_mode(0o755)).expect("the file is made executable");
    }

    fn contents(path: &Path) -> Vec<u8> {
        std::fs::read(path).expect("the file can be read")
    }

    /// The names in a folder, in order.
    fn names(folder: &Path) -> Vec<String> {
        let mut names = std::fs::read_dir(folder)
            .expect("the folder can be read")
            .map(|entry| entry.expect("an entry").file_name().to_string_lossy().into_owned())
            .collect::<Vec<_>>();
        names.sort();
        names
    }

    fn digest_of_bytes(bytes: &[u8]) -> String {
        use sha2::{Digest as _, Sha256};

        crate::utils::help::hex_encode(&Sha256::digest(bytes))
    }

    /// The error of a step that was to fail: what it staged is not printed, it holds files.
    fn failure<T>(result: anyhow::Result<T>) -> anyhow::Error {
        result.err().expect("the step failed")
    }

    /// The step, asked again when a stand-in is busy for a moment. The tests run side by side: a
    /// process another thread starts while this one writes a stand-in inherits the file, still
    /// open for writing, until it starts its own program, and the stand-in cannot be started in
    /// that instant (`is_busy_for_a_moment`). A step that failed so has put everything back.
    fn install(executable: &Path, installer: &Path, request: &CoreInstall) -> anyhow::Result<()> {
        use super::is_busy_for_a_moment;

        let mut result = install_core(executable, installer, request);
        while result.as_ref().is_err_and(is_busy_for_a_moment) {
            std::thread::sleep(std::time::Duration::from_millis(100));
            result = install_core(executable, installer, request);
        }
        result
    }

    fn request(name: &str, file: &Path, digest: &str, approved: bool, gid: u32) -> CoreInstall {
        CoreInstall {
            name: name.to_owned(),
            file: file.to_path_buf(),
            digest: digest.to_owned(),
            approved,
            gid,
        }
    }

    /// The installer of the service as a stand-in: it notes what it was asked, with the group it
    /// is told of, and answers as told.
    fn installer(folder: &Path, answer: &str) -> PathBuf {
        let record = folder.join("installer-record");
        let path = folder.join("clash-verge-service-install");
        write_executable(
            &path,
            format!(
                "#!/bin/sh\nprintf '%s\\n' \"$@\" \"$CLASH_VERGE_SERVICE_GID\" > '{}'\n{answer}\n",
                record.display()
            )
            .as_bytes(),
        );
        path
    }

    #[test]
    fn the_core_is_downloaded_from_the_releases_the_settings_name() {
        let releases = crate::platform_info::core_release_url();
        for address in [RELEASE_VERSION_URL, ALPHA_BASE_URL, RELEASE_DOWNLOAD_URL] {
            assert!(address.starts_with(releases), "{address} is not under {releases}");
        }
    }

    #[test]
    fn only_plain_version_tokens_reach_the_package_url() {
        assert!(is_usable_version("v1.19.30"));
        assert!(is_usable_version("alpha-c0e43eb"));
        for rejected in [
            "",
            ".",
            "..",
            "/etc/passwd",
            "v1.19.30 extra",
            "<html>nope</html>",
            &"v".repeat(65),
        ] {
            assert!(!is_usable_version(rejected), "accepted {rejected:?}");
        }
    }

    #[test]
    fn package_urls_pin_the_resolved_version() {
        let release = package_url(false, "v1.19.30").unwrap();
        let alpha = package_url(true, "alpha-c0e43eb").unwrap();
        assert!(release.contains("/releases/download/v1.19.30/"), "{release}");
        assert!(
            release.ends_with("-v1.19.30.gz") || release.ends_with("-v1.19.30.zip"),
            "{release}"
        );
        assert!(alpha.contains("/Prerelease-Alpha/"), "{alpha}");
    }

    // ---- Where the new core waits ----

    #[test]
    fn the_new_core_waits_beside_the_old_one_where_the_folder_can_be_written() {
        let (tree, _executable, target) = tree(&core("v1.0.0"));
        let elsewhere = TempDir::new().expect("a folder of the application's own");
        let staged = match stage(&target, elsewhere.path(), &package(&core("v9.9.9")), "v9.9.9", "v1.0.0")
            .expect("the new core is staged")
        {
            Staged::Beside(staged) => staged,
            #[cfg(target_os = "linux")]
            Staged::Administrators(_) => panic!("the new core waits elsewhere"),
        };
        assert_eq!(read_core_version(&staged.path).expect("the new core runs"), "v9.9.9");
        drop(staged);
        assert_eq!(names(tree.path()), ["clash-kde", "verge-mihomo"]);
        assert_eq!(names(elsewhere.path()), Vec::<String>::new());
    }

    #[test]
    fn a_package_that_is_not_the_version_it_was_taken_for_is_refused() {
        let (tree, _executable, target) = tree(&core("v1.0.0"));
        let elsewhere = TempDir::new().expect("a folder of the application's own");
        let error = failure(stage(
            &target,
            elsewhere.path(),
            &package(&core("v8.8.8")),
            "v9.9.9",
            "v1.0.0",
        ));
        assert!(
            format!("{error:#}").contains("the staged core reports v8.8.8, expected v9.9.9"),
            "{error:#}"
        );
        assert_eq!(names(tree.path()), ["clash-kde", "verge-mihomo"]);
        assert_eq!(contents(&target), core("v1.0.0"));
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn where_only_the_administrator_can_write_the_new_core_waits_elsewhere_with_a_copy_of_the_old_one() {
        // Root writes there too, so the refusal cannot be had where the tests run as root.
        // SAFETY: `geteuid` has no preconditions.
        if unsafe { libc::geteuid() } == 0 {
            return;
        }
        let old = core("v1.0.0");
        let bytes = core("v9.9.9");
        let (tree, _executable, target) = tree(&old);
        let elsewhere = TempDir::new().expect("a folder of the application's own");
        let folder = elsewhere.path().join("core-upgrade");
        std::fs::set_permissions(tree.path(), Permissions::from_mode(0o555))
            .expect("the folder is the administrator's");
        let staged = stage(&target, &folder, &package(&bytes), "v9.9.9", "v1.0.0");
        // The folder is the test's again, whatever came of it.
        std::fs::set_permissions(tree.path(), Permissions::from_mode(0o755)).expect("the folder is writable again");

        let staged = match staged.expect("the new core is staged elsewhere") {
            Staged::Administrators(staged) => staged,
            Staged::Beside(_) => panic!("the new core waits beside the core"),
        };
        assert_eq!(
            read_core_version(&staged.new.path).expect("the new core runs"),
            "v9.9.9"
        );
        assert_eq!(staged.digest, digest_of_bytes(&bytes));
        let previous = staged.previous.as_ref().expect("the old core is kept for the way back");
        assert_eq!(contents(&previous.file), old);
        assert_eq!(previous.digest, digest_of_bytes(&old));
        assert_eq!(names(tree.path()), ["clash-kde", "verge-mihomo"]);
        assert_eq!(names(&folder).len(), 2, "{:?}", names(&folder));
        let mode = std::fs::metadata(&folder)
            .expect("the folder is there")
            .permissions()
            .mode()
            & 0o777;
        assert_eq!(mode, 0o700);
        drop(staged);
        assert!(!folder.exists(), "the waiting folder is removed with them");
        assert!(elsewhere.path().is_dir(), "and nothing above it");
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn no_copy_is_kept_of_a_core_that_reported_no_version() {
        // Root writes there too, so the refusal cannot be had where the tests run as root.
        // SAFETY: `geteuid` has no preconditions.
        if unsafe { libc::geteuid() } == 0 {
            return;
        }
        let (_tree, _executable, target) = tree(&core("v1.0.0"));
        let elsewhere = TempDir::new().expect("a folder of the application's own");
        let folder = elsewhere.path().join("core-upgrade");
        std::fs::set_permissions(_tree.path(), Permissions::from_mode(0o555))
            .expect("the folder is the administrator's");
        let staged = stage(&target, &folder, &package(&core("v9.9.9")), "v9.9.9", "");
        std::fs::set_permissions(_tree.path(), Permissions::from_mode(0o755)).expect("the folder is writable again");
        let staged = match staged.expect("the new core is staged elsewhere") {
            Staged::Administrators(staged) => staged,
            Staged::Beside(_) => panic!("the new core waits beside the core"),
        };
        assert!(staged.previous.is_none());
        assert_eq!(names(&folder).len(), 1);
    }

    #[test]
    fn a_refusal_to_write_is_told_from_other_failures() {
        // Root writes there too, so the refusal cannot be had where the tests run as root.
        // SAFETY: `geteuid` has no preconditions.
        if unsafe { libc::geteuid() } == 0 {
            return;
        }
        let folder = TempDir::new().expect("a folder of its own");
        std::fs::set_permissions(folder.path(), Permissions::from_mode(0o555))
            .expect("the folder is the administrator's");
        let refused = failure(create_staging_file(folder.path(), OsStr::new("verge-mihomo")));
        std::fs::set_permissions(folder.path(), Permissions::from_mode(0o755)).expect("the folder is writable again");
        assert!(is_permission_denied(&refused), "{refused:#}");
        assert!(
            format!("{refused:#}").contains("verge-mihomo"),
            "it names the file: {refused:#}"
        );

        let (_tree, _executable, target) = tree(&core("v1.0.0"));
        let elsewhere = TempDir::new().expect("a folder of the application's own");
        let other = failure(stage(
            &target,
            elsewhere.path(),
            &package(&core("v8.8.8")),
            "v9.9.9",
            "v1.0.0",
        ));
        assert!(!is_permission_denied(&other), "{other:#}");
    }

    #[cfg(unix)]
    #[test]
    fn a_core_that_is_busy_for_a_moment_is_asked_again() {
        use super::is_busy_for_a_moment;

        let busy =
            anyhow::Error::new(std::io::Error::from_raw_os_error(libc::ETXTBSY)).context("failed to run the core -v");
        assert!(is_busy_for_a_moment(&busy));
        let other =
            anyhow::Error::new(std::io::Error::from_raw_os_error(libc::ENOENT)).context("failed to run the core -v");
        assert!(!is_busy_for_a_moment(&other));

        // Held open for writing elsewhere, as a process started at the same moment holds it.
        let (_waiting, file) = waiting(&core("v9.9.9"));
        let open = File::options()
            .write(true)
            .open(&file)
            .expect("the waiting core is held open for writing");
        let started = std::time::Instant::now();
        let asked = std::thread::spawn(move || super::read_staged_version(&file));
        std::thread::sleep(std::time::Duration::from_millis(250));
        drop(open);
        assert_eq!(
            asked
                .join()
                .expect("the thread ended")
                .expect("the core was asked again"),
            "v9.9.9"
        );
        assert!(
            started.elapsed() >= std::time::Duration::from_millis(200),
            "it waited for the core to be free: {:?}",
            started.elapsed()
        );
    }

    // ---- The privileged step ----

    #[test]
    fn the_new_core_is_put_beside_the_application_and_nothing_else_is_left() {
        let bytes = core("v9.9.9");
        let (tree, executable, target) = tree(&core("v1.0.0"));
        let (_waiting, file) = waiting(&bytes);
        install(
            &executable,
            &tree.path().join("no-installer"),
            &request("verge-mihomo", &file, &digest_of_bytes(&bytes), false, 1001),
        )
        .expect("the new core is put in place");
        assert_eq!(contents(&target), bytes);
        let mode = std::fs::metadata(&target)
            .expect("the core is there")
            .permissions()
            .mode()
            & 0o777;
        assert_eq!(mode, 0o755);
        assert_eq!(names(tree.path()), ["clash-kde", "verge-mihomo"]);
        assert!(file.is_file(), "the waiting file is left to the application");
    }

    #[test]
    fn a_file_that_is_not_the_checked_core_is_refused_and_the_core_stays() {
        let old = core("v1.0.0");
        let (tree, executable, target) = tree(&old);
        let (_waiting, file) = waiting(&core("v9.9.9"));
        let error = install(
            &executable,
            &tree.path().join("no-installer"),
            &request(
                "verge-mihomo",
                &file,
                &digest_of_bytes(b"what was checked"),
                false,
                1001,
            ),
        )
        .expect_err("it is refused");
        assert!(format!("{error:#}").contains("not what was checked"), "{error:#}");
        assert_eq!(contents(&target), old);
        assert_eq!(names(tree.path()), ["clash-kde", "verge-mihomo"]);
    }

    #[test]
    fn only_an_ordinary_file_becomes_one_of_the_application_s_cores() {
        let old = core("v1.0.0");
        let bytes = core("v9.9.9");
        let (tree, executable, target) = tree(&old);
        let (waiting, file) = waiting(&bytes);
        let digest = digest_of_bytes(&bytes);

        // A link to the waiting file: it is not followed, so the administrator reads what was looked at.
        let link = waiting.path().join("link");
        std::os::unix::fs::symlink(&file, &link).expect("the link is made");
        let error = install(
            &executable,
            &tree.path().join("no-installer"),
            &request("verge-mihomo", &link, &digest, false, 1001),
        )
        .expect_err("it is refused");
        assert!(format!("{error:#}").contains("symbolic links"), "{error:#}");
        // A folder.
        let error = install(
            &executable,
            &tree.path().join("no-installer"),
            &request("verge-mihomo", waiting.path(), &digest, false, 1001),
        )
        .expect_err("it is refused");
        assert!(format!("{error:#}").contains("is not an ordinary file"), "{error:#}");
        // A file that is not a core of the application is never replaced.
        let error = install(
            &executable,
            &tree.path().join("no-installer"),
            &request("clash-kde", &file, &digest, false, 1001),
        )
        .expect_err("it is refused");
        assert!(
            format!("{error:#}").contains("is not a core of the application"),
            "{error:#}"
        );
        // A digest that is no digest.
        let error = install(
            &executable,
            &tree.path().join("no-installer"),
            &request("verge-mihomo", &file, "abc", false, 1001),
        )
        .expect_err("it is refused");
        assert!(format!("{error:#}").contains("64 hexadecimal"), "{error:#}");

        assert_eq!(contents(&target), old);
        assert_eq!(contents(&tree.path().join("clash-kde")), b"the application");
        assert_eq!(names(tree.path()), ["clash-kde", "verge-mihomo"]);
    }

    #[test]
    fn the_installer_of_the_service_is_asked_for_the_core_in_its_place_with_its_digest() {
        let bytes = core("v9.9.9");
        let (tree, executable, target) = tree(&core("v1.0.0"));
        let (_waiting, file) = waiting(&bytes);
        let digest = digest_of_bytes(&bytes);
        let installer = installer(tree.path(), "exit 0");
        assert_eq!(service_installer_beside(&executable), installer);

        install(
            &executable,
            &installer,
            &request("verge-mihomo", &file, &digest, true, 4242),
        )
        .expect("the service takes the new core");
        let record = std::fs::read_to_string(tree.path().join("installer-record"))
            .expect("the stand-in noted what it was asked");
        assert_eq!(
            record,
            format!("--install-core\n{}\n--sha256\n{digest}\n4242\n", target.display())
        );
        assert_eq!(contents(&target), bytes);
        // No link to the previous core is left behind.
        assert_eq!(
            names(tree.path()),
            [
                "clash-kde",
                "clash-verge-service-install",
                "installer-record",
                "verge-mihomo"
            ]
        );
    }

    #[test]
    fn a_service_that_refuses_the_new_core_gets_the_previous_one_back() {
        let old = core("v1.0.0");
        let bytes = core("v9.9.9");
        let (tree, executable, target) = tree(&old);
        let (_waiting, file) = waiting(&bytes);
        let installer = installer(tree.path(), "echo 'refused by the stand-in' >&2; exit 1");

        let error = install(
            &executable,
            &installer,
            &request("verge-mihomo", &file, &digest_of_bytes(&bytes), true, 4242),
        )
        .expect_err("the service refused it");
        assert!(
            format!("{error:#}").contains("the service did not take the new core: refused by the stand-in"),
            "{error:#}"
        );
        assert_eq!(contents(&target), old);
        assert_eq!(
            names(tree.path()),
            [
                "clash-kde",
                "clash-verge-service-install",
                "installer-record",
                "verge-mihomo"
            ]
        );
    }

    #[test]
    fn where_there_was_no_core_before_the_new_one_stays_when_the_service_refuses_it() {
        // Nothing can be put back where nothing was.
        let bytes = core("v9.9.9");
        let folder = TempDir::new().expect("a folder of its own");
        let executable = folder.path().join("clash-kde");
        std::fs::write(&executable, b"the application").expect("the application is written");
        let (_waiting, file) = waiting(&bytes);
        let installer = installer(folder.path(), "exit 1");

        install(
            &executable,
            &installer,
            &request("verge-mihomo-alpha", &file, &digest_of_bytes(&bytes), true, 4242),
        )
        .expect_err("the service refused it");
        assert_eq!(contents(&folder.path().join("verge-mihomo-alpha")), bytes);
        assert_eq!(
            names(folder.path()),
            [
                "clash-kde",
                "clash-verge-service-install",
                "installer-record",
                "verge-mihomo-alpha"
            ]
        );
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn what_the_question_for_the_password_ended_in_is_read_from_pkexec() {
        use super::elevated_outcome;
        use std::os::unix::process::ExitStatusExt as _;
        use std::process::{ExitStatus, Output};

        /// What `pkexec` ended with, and what it said.
        fn answered(code: Option<i32>, stderr: &str) -> Output {
            Output {
                status: code.map_or_else(|| ExitStatus::from_raw(9), |code| ExitStatus::from_raw(code << 8)),
                stdout: Vec::new(),
                stderr: stderr.as_bytes().to_vec(),
            }
        }

        elevated_outcome(Ok(answered(Some(0), ""))).expect("the step succeeded");
        for code in [126, 127] {
            let error = elevated_outcome(Ok(answered(Some(code), ""))).expect_err("nothing was installed");
            assert!(error.is::<PasswordNotGiven>(), "{error:#}");
        }
        let error = elevated_outcome(Ok(answered(
            Some(127),
            "clash-kde: error while loading shared libraries: libQt6Core.so.6",
        )))
        .expect_err("nothing was installed");
        assert!(!error.is::<PasswordNotGiven>(), "the step could not start: {error:#}");
        let error = elevated_outcome(Ok(answered(Some(1), "first line\n\n  the reason  \n")))
            .expect_err("nothing was installed");
        assert!(format!("{error:#}").contains("ended with 1: the reason"), "{error:#}");
        let error = elevated_outcome(Ok(answered(None, ""))).expect_err("nothing was installed");
        assert!(format!("{error:#}").contains("ended by a signal"), "{error:#}");
        let error = elevated_outcome(Err(std::io::Error::other("No such file or directory")))
            .expect_err("nothing was installed");
        assert!(
            format!("{error:#}").contains("pkexec could not be started"),
            "{error:#}"
        );
    }

    #[test]
    fn the_step_is_asked_for_what_the_command_takes() {
        use super::CoreInstall as Request;
        let mut request = Request::new("verge-mihomo", "/waiting/verge-mihomo", "abc", false);
        assert_eq!(request.gid, crate::platform_info::current_gid());
        assert_eq!(
            request.arguments(),
            [
                "--install-core",
                "verge-mihomo",
                "--file",
                "/waiting/verge-mihomo",
                "--sha256",
                "abc"
            ]
        );
        request.approved = true;
        request.gid = 4242;
        assert_eq!(
            request.arguments(),
            [
                "--install-core",
                "verge-mihomo",
                "--file",
                "/waiting/verge-mihomo",
                "--sha256",
                "abc",
                "--approved",
                "--gid",
                "4242",
            ]
        );
    }
}
