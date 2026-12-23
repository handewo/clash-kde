// Ported from Clash Verge Rev, `src-tauri/src/feat/executor.rs` (GPL-3.0-only).

use super::effects::{AfterCommit, Effect, EffectPlan};
use crate::core::notify::{Refresh, announce};
use crate::{
    config::{
        Config, IVerge,
        snapshot::{capture_config_files, restore_files},
    },
    core::auto_backup,
    core::{CoreManager, autostart, logger, manager::ConfigUpdateGuard, proxy_control, tray},
};
use anyhow::Result;
use clash_verge_draft::DraftTransaction;
use clash_verge_logging::{Type, logging, logging_error};
use serde_yaml_ng::Mapping;
use std::sync::Arc;
use tokio::sync::MutexGuard;

pub(super) enum Patch<'a> {
    Verge { patch: &'a IVerge, persist: bool },
    Clash(&'a Mapping),
}

async fn ensure_restart(manager: &CoreManager) -> Result<()> {
    Config::generate().await?;
    let previous = manager.current_core_readiness_generation();
    let result = manager.restart_core_during_config_update().await;
    if result.is_ok()
        || manager
            .current_core_readiness_generation()
            .is_some_and(|current| Some(current) != previous)
    {
        Config::runtime().await.apply();
    }
    result?;
    Ok(())
}

async fn ensure_effect(
    effect: Effect,
    patch: &IVerge,
    manager: &CoreManager,
    update: &ConfigUpdateGuard<'_>,
) -> Result<()> {
    match effect {
        Effect::RestartCore => {
            ensure_restart(manager).await?;
        }
        Effect::ClashConfig => {
            manager.update_config_in_patch(update).await?;
        }
        Effect::Autostart => autostart::update_launch().await?,
        Effect::Language => {
            if let Some(language) = &patch.language {
                // "auto", and anything else that names no bundled language, is
                // the system's language; `set_locale` would make it the default.
                clash_verge_i18n::sync_locale(Some(language.as_str()));
            }
        }
        Effect::SystemProxy => {
            let _lifecycle = manager.lifecycle_lock.lock().await;
            // Disabling only writes OS state and must remain available when the Core is stopped.
            if Config::verge()
                .await
                .latest_arc()
                .enable_system_proxy
                .unwrap_or_default()
            {
                manager.apply_proxy_after_start().await?;
            } else {
                proxy_control::apply().await?;
                proxy_control::refresh_guard().await?;
            }
        }
        Effect::Hotkey => {
            if let Err(err) = crate::core::hotkey::Hotkey::global().sync_from_config().await {
                logging!(warn, Type::Hotkey, "failed to sync global shortcuts: {err:#}");
            }
        }
        Effect::TrayMenu => tray::Tray::global().update_menu().await?,
        Effect::TrayIcon => {
            tray::Tray::global()
                .update_icon(&Config::verge().await.latest_arc())
                .await?;
        }
        Effect::TrayTooltip => tray::Tray::global().update_tooltip().await?,
        Effect::TrayClick => tray::Tray::global().update_click_behavior().await?,
        Effect::Lightweight => {
            // Kept as a setting of the configuration format; nothing acts on
            // it yet.
            logging!(debug, Type::Window, "lightweight mode changed; nothing acts on it yet");
        }
        Effect::LogLevel => logger::Logger::global().update_log_level(patch.get_log_level())?,
        Effect::LogFile => {
            logger::update_log_config(
                patch.app_log_max_size.unwrap_or(128),
                patch.app_log_max_count.unwrap_or(8),
            )
            .await?;
        }
    }
    Ok(())
}

pub(super) async fn apply(config_write: &MutexGuard<'_, ()>, patch: Patch<'_>, effects: EffectPlan) -> Result<()> {
    let manager = CoreManager::global();
    let update = manager.claim_config_update(config_write)?;
    let clash = Config::clash().await;
    let verge = Config::verge().await;
    let runtime = Config::runtime().await;
    let transaction = match patch {
        Patch::Verge { .. } => DraftTransaction::begin(vec![&verge, &runtime])?,
        Patch::Clash(_) => DraftTransaction::begin(vec![&clash, &runtime])?,
    };
    let original_runtime = runtime.data_arc();
    let mut snapshots = capture_config_files().await?;
    let empty = IVerge::default();
    let verge_patch = match &patch {
        Patch::Verge { patch, .. } => patch,
        Patch::Clash(_) => &empty,
    };
    match &patch {
        Patch::Verge { patch, .. } => verge.edit_draft(|draft| draft.patch_config(patch)),
        Patch::Clash(patch) => clash.edit_draft(|draft| draft.patch_config(patch)),
    }
    let result: Result<()> = async {
        for effect in effects.before_commit.iter().copied() {
            let result = Box::pin(ensure_effect(effect, verge_patch, manager, &update)).await;
            if matches!(patch, Patch::Clash(_)) && matches!(effect, Effect::TrayMenu | Effect::TrayIcon) {
                // Tray failures must not reject an applied Clash mode change.
                logging_error!(Type::Tray, result);
            } else {
                result?;
            }
        }
        match patch {
            Patch::Verge { persist: true, .. } => verge.latest_arc().save_file().await?,
            Patch::Verge { persist: false, .. } => {}
            Patch::Clash(_) => clash.latest_arc().save_config().await?,
        }
        Ok(())
    }
    .await;
    if let Err(error) = result {
        transaction.rollback();
        if !Arc::ptr_eq(&original_runtime, &runtime.data_arc()) {
            announce(Refresh::Clash);
            // The Core already loaded this runtime; restoring its file would only hide that state.
            let runtime_path = crate::utils::dirs::app_home_dir()?.join(crate::constants::files::RUNTIME_CONFIG);
            snapshots.retain(|snapshot| snapshot.path != runtime_path);
        }
        return match restore_files(&snapshots).await {
            Ok(()) => Err(error),
            Err(rollback_error) => Err(proxy_control::rollback_failure(error, rollback_error)),
        };
    }
    transaction.commit();
    match patch {
        Patch::Verge { .. } => {
            if effects.before_commit.contains(&Effect::ClashConfig) {
                announce(Refresh::Clash);
            }
            for effect in effects.after_commit {
                match effect {
                    AfterCommit::BackupSettings => auto_backup::publish_settings(&verge.data_arc()),
                }
            }
            announce(Refresh::Verge);
        }
        Patch::Clash(_) => announce(Refresh::Clash),
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn config_claim_is_exclusive_and_released_on_drop() -> Result<()> {
        let write_lock = tokio::sync::Mutex::new(());
        let write = write_lock.lock().await;
        let manager = CoreManager::default();
        let first = manager.claim_config_update(&write)?;
        assert!(manager.claim_config_update(&write).is_err());
        drop(first);
        assert!(manager.claim_config_update(&write).is_ok());
        drop(write);
        Ok(())
    }

    #[test]
    fn following_the_system_is_the_systems_language_not_the_default() {
        // `set_locale` would make "auto" Chinese, Clash Verge Rev's default
        // language: the setting means whatever the system's locale names.
        assert_eq!(
            clash_verge_i18n::current_language(Some("auto")),
            clash_verge_i18n::system_language()
        );
        // A language of the application resolves as before.
        assert_eq!(clash_verge_i18n::current_language(Some("pt-BR")), "pt");
    }
}
