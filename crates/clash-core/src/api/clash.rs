// Ported from Clash Verge Rev, `src-tauri/src/api/clash.rs` (GPL-3.0-only).

use super::{CmdResult, CommandFailure, WithErrorCode as _, coded_error, proxy_aware_coded_error, proxy_aware_error};
use crate::core::notify::NoticeStatus;
use crate::feat;
use crate::utils::{dirs, help};
use crate::{
    api::StringifyErr as _,
    config::{ClashInfo, Config, mihomo_yaml, profiles::save_committed_profiles},
    constants,
    core::{
        CoreManager, handle,
        validate::{CoreConfigValidator, ValidationOutcome},
    },
};
use clash_verge_logging::{Type, logging, logging_error};
use tokio::fs;
use tristr::alias::String;

pub async fn copy_clash_env() -> CmdResult {
    feat::copy_clash_env().await.stringify_err()
}

pub async fn get_clash_info() -> CmdResult<ClashInfo> {
    Ok(Config::clash().await.data_arc().get_client_info())
}

pub async fn patch_clash_config(payload: crate::api::types::YamlMapping) -> CmdResult {
    feat::patch_clash(&payload.0)
        .await
        .map_err(|error| proxy_aware_coded_error(&error, "CLASH_CONFIG_UPDATE_FAILED"))
}

pub async fn patch_clash_mode(payload: std::string::String) -> CmdResult {
    let payload: String = payload.into();
    feat::change_clash_mode(payload)
        .await
        .with_error_code("CLASH_MODE_UPDATE_FAILED")
}

/// Reads the saved mode without depending on strict mihomo `/configs` deserialization.
pub async fn get_clash_mode() -> CmdResult<Option<std::string::String>> {
    Ok(Config::clash().await.data_arc().get_mode())
}

pub async fn change_clash_core(clash_core: std::string::String) -> CmdResult<Option<CommandFailure>> {
    let clash_core: String = clash_core.into();
    logging!(info, Type::Config, "changing core to {clash_core}");

    match CoreManager::global().change_core(&clash_core).await {
        Ok(_) => {
            logging_error!(Type::Core, save_committed_profiles().await);

            match CoreManager::global().restart_core().await {
                Ok(_) => {
                    handle::Handle::notice(NoticeStatus::ConfigCoreChangeSuccess, clash_core.as_str());
                    handle::Handle::refresh_clash();
                    Ok(None)
                }
                Err(err) => {
                    let failed = err.context("core changed but failed to restart");
                    let error_msg: String = format!("{failed:#}").into();
                    handle::Handle::notice(NoticeStatus::ConfigCoreChangeError, error_msg.as_str());
                    logging!(error, Type::Core, "core changed but failed to restart: {error_msg}");
                    Ok(Some(proxy_aware_coded_error(&failed, "CORE_CHANGE_FAILED")))
                }
            }
        }
        Err(err) => {
            let error_msg: String = format!("{err:#}").into();
            logging!(error, Type::Core, "failed to change core: {error_msg}");
            handle::Handle::notice(NoticeStatus::ConfigCoreChangeError, error_msg.as_str());
            Ok(Some(proxy_aware_coded_error(&err, "CORE_CHANGE_FAILED")))
        }
    }
}

pub async fn restart_core() -> CmdResult {
    logging_error!(Type::Core, save_committed_profiles().await);
    let result = CoreManager::global()
        .restart_core()
        .await
        .map_err(|error| proxy_aware_coded_error(&error, "CORE_RESTART_FAILED"));
    if result.is_ok() {
        handle::Handle::refresh_clash();
    }
    result
}

/// Replaces the managed core binary atomically instead of letting mihomo overwrite itself.
///
/// Where the folder of the core is the administrator's, the desktop is asked for the password;
/// when it is not given the failure carries a code of its own, for the window to say so in its
/// own words.
pub async fn upgrade_clash_core(force: bool) -> CmdResult<feat::CoreUpgradeReport> {
    let report = match feat::upgrade_core(force).await {
        Ok(report) => report,
        Err(error) if error.is::<feat::PasswordNotGiven>() => {
            return Err(coded_error(
                "CORE_UPGRADE_PASSWORD_NOT_GIVEN",
                format_args!("{error:#}"),
            ));
        }
        Err(error) => return Err(coded_error("CORE_UPGRADE_FAILED", format_args!("{error:#}"))),
    };
    if report.upgraded {
        handle::Handle::refresh_clash();
    }
    Ok(report)
}

/// Asks the release whether it has a newer core than the one installed: what "Upgrade core"
/// asks before it opens the folder of the core and starts.
pub async fn check_core_upgrade() -> CmdResult<feat::CoreUpgradeCheck> {
    feat::check_core_upgrade().await.with_error_code("CORE_UPGRADE_FAILED")
}

pub async fn test_delay(url: std::string::String) -> CmdResult<u32> {
    let url: String = url.into();
    let result = match feat::test_delay(url).await {
        Ok(delay) => delay,
        Err(e) => {
            logging!(error, Type::Cmd, "get clash delay failed: {e:#}");
            10000u32
        }
    };
    Ok(result)
}

pub async fn save_dns_config(dns_config: crate::api::types::YamlMapping) -> CmdResult {
    use crate::utils::dirs;
    use tokio::fs;

    let dns_path = dirs::app_home_dir().stringify_err()?.join(constants::files::DNS_CONFIG);

    let yaml_str = mihomo_yaml::serialize_for_export(&dns_config.0).stringify_err()?;
    fs::write(&dns_path, yaml_str).await.stringify_err()?;
    logging!(info, Type::Config, "DNS config saved to {dns_path:?}");

    Ok(())
}

/// Saves the DNS overwrite file as typed, in place of what it held, and says
/// whether the core takes the new text. What it does not take is not left in
/// the file: the text that was there is put back.
///
/// The file has to hold a mapping, the `dns` section of a configuration, as
/// `apply_dns_config` reads it: anything else is refused before it is written.
/// Then its syntax is checked as that of a fragment. With `apply` the file is
/// put in force at once, and put back when that fails.
pub async fn save_dns_config_file(file_data: std::string::String, apply: bool) -> CmdResult<ValidationOutcome> {
    let file_data: String = file_data.into();
    if let Err(reason) = dns_mapping(&file_data) {
        return Ok(ValidationOutcome::invalid_from_message(reason));
    }

    let dns_path = dirs::app_home_dir().stringify_err()?.join(constants::files::DNS_CONFIG);
    let (outcome, previous) = save_checked_file(&dns_path, &file_data, async |path: &str| {
        CoreConfigValidator::validate_config_file_outcome(path, Some(true)).await
    })
    .await?;
    if !outcome.is_valid() {
        logging!(warn, Type::Config, "DNS config refused: {outcome}");
        return Ok(outcome);
    }
    logging!(info, Type::Config, "DNS config saved to {dns_path:?}");

    if !apply {
        return Ok(ValidationOutcome::Valid);
    }

    if let Err(error) = apply_dns_config(true).await {
        logging!(error, Type::Config, "the DNS config could not be put in force: {error}");
        restore_file(&dns_path, previous.as_deref()).await?;
        return Err(error);
    }

    Ok(ValidationOutcome::Valid)
}

/// The mapping the DNS overwrite file has to hold, or why a text is not one.
fn dns_mapping(text: &str) -> std::result::Result<serde_yaml_ng::Mapping, std::string::String> {
    serde_yaml_ng::from_str::<serde_yaml_ng::Mapping>(text).map_err(|error| {
        format!("The file has to hold a mapping, as the `dns` section of a configuration does: {error}")
    })
}

/// Writes `text` to a file and has `check` judge the file as it lies there.
/// The outcome is the check's, with what the file held before. Unless the
/// check takes the file, that is put back (the file is removed when it held
/// nothing), and when the check itself fails nothing is left of the new text.
async fn save_checked_file(
    path: &std::path::Path,
    text: &str,
    check: impl AsyncFn(&str) -> anyhow::Result<ValidationOutcome>,
) -> CmdResult<(ValidationOutcome, Option<std::string::String>)> {
    let previous = match fs::read_to_string(path).await {
        Ok(content) => Some(content),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
        Err(error) => return Err(CommandFailure::plain(error)),
    };

    fs::write(path, text).await.stringify_err()?;

    let path_str = path.to_string_lossy();
    let outcome = match check(&path_str).await {
        Ok(outcome) => outcome,
        Err(error) => {
            restore_file(path, previous.as_deref()).await?;
            return Err(error.to_string().into());
        }
    };
    if !outcome.is_valid() {
        restore_file(path, previous.as_deref()).await?;
    }

    Ok((outcome, previous))
}

/// Puts back what a file held, or removes it when there was none.
async fn restore_file(path: &std::path::Path, text: Option<&str>) -> CmdResult {
    match text {
        Some(text) => fs::write(path, text).await.stringify_err(),
        None => match fs::remove_file(path).await {
            Ok(()) => Ok(()),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(error) => Err(CommandFailure::plain(error)),
        },
    }
}

pub fn take_dns_override_notice() -> bool {
    crate::config::dns::take_dns_override_notice()
}

pub async fn set_dns_override(
    profile_uid: std::string::String,
    enabled: bool,
    confirmation: Option<std::string::String>,
) -> CmdResult<feat::DnsOverrideOutcome> {
    let profile_uid: String = profile_uid.into();
    let confirmation = confirmation.map(String::from);
    feat::set_dns_override(profile_uid, enabled, confirmation)
        .await
        .map_err(|error| proxy_aware_coded_error(&error, "DNS_OVERRIDE_UPDATE_FAILED"))
}

pub async fn apply_dns_config(apply: bool) -> CmdResult {
    if apply {
        let dns_path = dirs::app_home_dir().stringify_err()?.join(constants::files::DNS_CONFIG);

        if !dns_path.exists() {
            logging!(warn, Type::Config, "DNS config file not found: {}", dns_path.display());
            return Err("DNS config file not found".into());
        }

        let dns_yaml = fs::read_to_string(&dns_path).await.stringify_err_log(|e| {
            logging!(
                error,
                Type::Config,
                "Failed to read DNS config {}: {e}",
                dns_path.display()
            );
        })?;

        serde_yaml_ng::from_str::<serde_yaml_ng::Mapping>(&dns_yaml).stringify_err_log(|e| {
            logging!(
                error,
                Type::Config,
                "Failed to parse DNS config {}: {e}",
                dns_path.display()
            );
        })?;

        CoreManager::global().update_config_checked().await.map_err(|error| {
            logging!(error, Type::Config, "failed to apply the config with DNS: {error:#}");
            proxy_aware_error(&error)
        })?;

        logging!(info, Type::Config, "DNS config successfully applied");
    } else {
        logging!(info, Type::Config, "DNS settings disabled, regenerating config");

        CoreManager::global().update_config_checked().await.map_err(|error| {
            logging!(error, Type::Config, "failed to apply the regenerated config: {error:#}");
            proxy_aware_error(&error)
        })?;

        logging!(info, Type::Config, "Config regenerated successfully");
    }

    handle::Handle::refresh_clash();
    Ok(())
}

pub async fn get_dns_config_content() -> CmdResult<Option<std::string::String>> {
    use crate::utils::dirs;
    use tokio::fs;

    let dns_path = dirs::app_home_dir().stringify_err()?.join(constants::files::DNS_CONFIG);

    match fs::read_to_string(&dns_path).await {
        Ok(content) => Ok(Some(content)),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(error) => Err(CommandFailure::plain(error)),
    }
}

pub async fn validate_dns_config() -> CmdResult<ValidationOutcome> {
    let app_dir = dirs::app_home_dir().stringify_err()?;
    let dns_path = app_dir.join(constants::files::DNS_CONFIG);
    let dns_path_str = dns_path.to_str().unwrap_or_default();

    if !dns_path.exists() {
        return Ok(ValidationOutcome::invalid_from_message("DNS config file not found"));
    }

    // A fragment, not a runnable config; the merged result is validated on apply.
    CoreConfigValidator::validate_config_file_outcome(dns_path_str, Some(true))
        .await
        .stringify_err()
}

/// Hands the DNS overwrite file to the program the system opens such files
/// with, as `view_profile` does a profile's. Nothing is written: what the
/// editor holds that is not saved yet is not in the file the other program
/// starts from.
pub fn view_dns_config() -> CmdResult {
    open_dns_file(&dirs::app_home_dir().stringify_err()?.join(constants::files::DNS_CONFIG))
}

/// The same for the file at `dns_path`: one that is not there is not handed over.
fn open_dns_file(dns_path: &std::path::Path) -> CmdResult {
    if !dns_path.exists() {
        return Err(coded_error(
            "DNS_CONFIG_OPEN_FAILED",
            format!("file not found \"{}\"", dns_path.display()),
        ));
    }
    help::open_file(dns_path.to_path_buf()).with_error_code("DNS_CONFIG_OPEN_FAILED")
}

pub async fn get_clash_logs() -> CmdResult<Vec<std::string::String>> {
    let logs = CoreManager::global().get_clash_logs().await.unwrap_or_default();
    Ok(logs)
}

#[cfg(test)]
// A test stops at the first thing that is not as it expected.
#[allow(clippy::expect_used, clippy::panic)]
mod tests {
    use super::{ValidationOutcome, dns_mapping, open_dns_file, save_checked_file};

    /// A check that ends at once with `outcome`, whatever file it is given.
    fn always(outcome: ValidationOutcome) -> impl AsyncFn(&str) -> anyhow::Result<ValidationOutcome> {
        move |_: &str| std::future::ready(Ok(outcome.clone()))
    }

    /// A check that cannot be run at all.
    fn failing(_: &str) -> std::future::Ready<anyhow::Result<ValidationOutcome>> {
        std::future::ready(Err(anyhow::anyhow!("the core could not be run")))
    }

    fn file(path: &std::path::Path) -> std::string::String {
        std::fs::read_to_string(path).expect("the file can be read")
    }

    #[test]
    fn the_dns_file_has_to_hold_a_mapping() {
        assert!(dns_mapping("enable: true\nnameserver:\n  - 1.1.1.1\n").is_ok());
        assert!(dns_mapping("{}\n").is_ok());
        // Nothing written is an empty mapping, which overrides nothing.
        assert!(dns_mapping("").expect("an empty file is an empty mapping").is_empty());
        for text in ["- 1.1.1.1\n", "just text\n"] {
            let reason = dns_mapping(text).expect_err("not a mapping");
            assert!(reason.starts_with("The file has to hold a mapping"), "{reason}");
        }
    }

    #[test]
    fn a_dns_file_that_is_not_there_is_not_handed_over() {
        // No program is started on either branch: this one has nothing to hand over.
        let dir = tempfile::tempdir().expect("a folder of its own");
        let error = open_dns_file(&dir.path().join("dns_config.yaml")).expect_err("there is no file");
        assert_eq!(error.code.as_deref(), Some("DNS_CONFIG_OPEN_FAILED"));
        assert!(error.detail.contains("dns_config.yaml"), "{error:?}");
    }

    #[tokio::test]
    async fn a_text_the_check_takes_is_written() {
        let dir = tempfile::tempdir().expect("a folder of its own");
        let path = dir.path().join("dns_config.yaml");
        std::fs::write(&path, "enable: true\n").expect("written");
        let (outcome, previous) = save_checked_file(&path, "enable: false\n", always(ValidationOutcome::Valid))
            .await
            .expect("saved");
        assert!(outcome.is_valid());
        assert_eq!(previous.as_deref(), Some("enable: true\n"));
        assert_eq!(file(&path), "enable: false\n");
    }

    #[tokio::test]
    async fn what_the_check_refuses_is_not_left_in_the_file() {
        let dir = tempfile::tempdir().expect("a folder of its own");
        let path = dir.path().join("dns_config.yaml");
        std::fs::write(&path, "enable: true\n").expect("written");
        let check = always(ValidationOutcome::invalid_from_message("YAML syntax error"));
        let (outcome, previous) = save_checked_file(&path, "enable: [false\n", check)
            .await
            .expect("the check ran");
        assert!(!outcome.is_valid());
        assert_eq!(previous.as_deref(), Some("enable: true\n"));
        assert_eq!(file(&path), "enable: true\n");
    }

    #[tokio::test]
    async fn a_file_that_was_not_there_is_removed_again() {
        let dir = tempfile::tempdir().expect("a folder of its own");
        let path = dir.path().join("dns_config.yaml");
        let check = always(ValidationOutcome::invalid_from_message("YAML syntax error"));
        let (outcome, previous) = save_checked_file(&path, "enable: false\n", check)
            .await
            .expect("the check ran");
        assert!(!outcome.is_valid());
        assert!(previous.is_none(), "nothing was there before");
        assert!(!path.exists(), "the refused text is not left as a new file");
    }

    #[tokio::test]
    async fn a_check_that_cannot_run_leaves_the_file_as_it_was() {
        let dir = tempfile::tempdir().expect("a folder of its own");
        let path = dir.path().join("dns_config.yaml");
        std::fs::write(&path, "enable: true\n").expect("written");
        let error = save_checked_file(&path, "enable: false\n", failing)
            .await
            .expect_err("not checked");
        assert!(error.detail.contains("the core could not be run"), "{error:?}");
        assert_eq!(file(&path), "enable: true\n");
    }
}
