use crate::config::Config;
use anyhow::Result;
use clash_verge_logging::{Type, logging, logging_error};

/// Makes the application start with the session, or not, as configured.
///
/// A failure is logged and otherwise ignored, as it was upstream: it must not
/// reject the settings change that asked for it.
pub async fn update_launch() -> Result<()> {
    let enable_auto_launch = { Config::verge().await.latest_arc().enable_auto_launch };
    let is_enable = enable_auto_launch.unwrap_or(false);
    logging!(info, Type::System, "Setting auto-launch enabled state to: {is_enable}");

    logging_error!(Type::System, "{:?}", crate::ports::autostart().set_enabled(is_enable));

    Ok(())
}
