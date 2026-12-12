// Ported from Clash Verge Rev, `src-tauri/src/cmd/profile.rs` (GPL-3.0-only).
//
// The switching of the active profile lived in the command layer upstream. It
// is a use case that the rest of the backend calls too, so it is one here.

//! Switching the active profile: stage the choice, have the core load it, and
//! go back to the previous one when that fails.

use crate::command_error::{CmdResult, StringifyErr as _, coded_error};
use crate::config::Config;
use crate::config::IProfiles;
use crate::config::profiles::{self, PROFILE_WRITE_LOCK, save_committed_profiles};
use crate::core::notify::NoticeStatus;
use crate::core::validate::ValidationOutcome;
use crate::core::validation_notice::{ValidationNoticeTarget, handle_validation_notice};
use crate::core::{CoreManager, handle};
use crate::ports::WindowState;
use crate::utils::window_manager::WindowManager;
use clash_verge_draft::Draft;
use clash_verge_logging::{Type, logging};
use std::mem::DropGuard;
use std::sync::atomic::{AtomicBool, Ordering};
use tristr::alias::String;

static CURRENT_SWITCHING_PROFILE: AtomicBool = AtomicBool::new(false);

/// Makes `target` the active profile and has the core load it.
///
/// A second request while one is running answers `Busy`. When the core does
/// not accept the new profile, the previous one is restored.
#[tracing::instrument(skip_all, level = "info", fields(target = ?target))]
pub async fn switch_profile(target: Option<String>) -> CmdResult<ValidationOutcome> {
    if CURRENT_SWITCHING_PROFILE
        .compare_exchange(false, true, Ordering::Acquire, Ordering::Relaxed)
        .is_err()
    {
        logging!(info, Type::Cmd, "当前正在切换配置，放弃请求");
        return Ok(ValidationOutcome::Busy);
    }
    let _switching_profile = DropGuard::new((), |()| {
        CURRENT_SWITCHING_PROFILE.store(false, Ordering::Release);
    });
    let _profile_write_guard = PROFILE_WRITE_LOCK.lock().await;

    let target_profile = target.as_ref();

    let previous_profile = Config::profiles().await.data_arc().current.clone();

    Config::profiles().await.edit_draft(|d| {
        d.patch_current(target_profile);
    });

    perform_config_update(target_profile, previous_profile.as_ref())
        .await
        .map_err(|error| coded_error("PROFILE_SWITCH_FAILED", error))
}

async fn restore_previous_profile(prev_profile: &String) -> CmdResult<()> {
    logging!(info, Type::Cmd, "尝试恢复到之前的配置: {}", prev_profile);
    Config::profiles()
        .await
        .edit_draft(|d| d.patch_current(Some(prev_profile)));
    Config::profiles().await.apply();
    crate::runtime::AsyncHandler::spawn(|| async move {
        if let Err(e) = save_committed_profiles().await {
            logging!(warn, Type::Cmd, "异步保存恢复配置文件失败: {e:#}");
        }
    });
    Ok(())
}

async fn commit_current_profile(profiles: &Draft<IProfiles>, current: Option<String>) -> anyhow::Result<()> {
    profiles.discard();
    let Some(current) = current else {
        return Ok(());
    };

    profiles
        .with_data_modify(|mut committed| async move {
            committed.patch_current(Some(&current));
            Ok((committed, ()))
        })
        .await
}

async fn handle_success(current_value: Option<&String>) -> CmdResult<ValidationOutcome> {
    commit_current_profile(&Config::profiles().await, current_value.cloned())
        .await
        .stringify_err()?;
    // Runtime refresh and tray rebuilding happen after saved node selections are restored.
    profiles::activate_selected_nodes();

    if let Err(e) = save_committed_profiles().await {
        logging!(warn, Type::Cmd, "异步保存配置文件失败: {e:#}");
    }

    if let Some(current) = current_value
        && WindowManager::get_main_window_state() != WindowState::NotExist
    {
        handle::Handle::notify_profile_changed(current);
    }

    Ok(ValidationOutcome::Valid)
}

async fn discard_and_restore(current_profile: Option<&String>) -> CmdResult<()> {
    Config::profiles().await.discard();
    if let Some(prev_profile) = current_profile {
        restore_previous_profile(prev_profile).await?;
    }
    Ok(())
}

async fn handle_validation_failure(
    outcome: ValidationOutcome,
    current_profile: Option<&String>,
) -> CmdResult<ValidationOutcome> {
    logging!(warn, Type::Cmd, "配置验证失败: {}", outcome);
    discard_and_restore(current_profile).await?;
    if !matches!(outcome, ValidationOutcome::Busy) {
        handle_validation_notice(&outcome, ValidationNoticeTarget::Runtime, "runtime config");
    }
    Ok(outcome)
}

async fn handle_update_error<E: std::fmt::Display>(
    e: E,
    current_profile: Option<&String>,
) -> CmdResult<ValidationOutcome> {
    logging!(warn, Type::Cmd, "更新过程发生错误: {}", e,);
    discard_and_restore(current_profile).await?;
    let message: String = e.to_string().into();
    handle::Handle::notice(NoticeStatus::ConfigValidateBootError, message.as_str());
    Ok(ValidationOutcome::invalid_from_message(message))
}

async fn run_profile_config_update_transition<Update, UpdateFuture>(
    update_config: Update,
) -> anyhow::Result<ValidationOutcome>
where
    Update: FnOnce() -> UpdateFuture,
    UpdateFuture: std::future::Future<Output = anyhow::Result<ValidationOutcome>>,
{
    update_config().await
}

async fn perform_config_update(
    current_value: Option<&String>,
    current_profile: Option<&String>,
) -> CmdResult<ValidationOutcome> {
    let update_result = run_profile_config_update_transition(|| CoreManager::global().update_config_forced()).await;

    match update_result {
        Ok(outcome) if outcome.is_valid() => handle_success(current_value).await,
        Ok(outcome) => handle_validation_failure(outcome, current_profile).await,
        Err(e) => handle_update_error(e, current_profile).await,
    }
}

#[cfg(test)]
mod tests {
    use super::{commit_current_profile, run_profile_config_update_transition};
    use crate::config::{IProfiles, PrfItem};
    use crate::core::validate::ValidationOutcome;
    use clash_verge_draft::Draft;
    use std::{
        sync::{
            Arc,
            atomic::{AtomicBool, Ordering},
        },
        task::Poll,
        time::Duration,
    };
    use tokio::sync::Barrier;

    struct CancellationProbe {
        cancelled: Arc<AtomicBool>,
        completed: Arc<AtomicBool>,
    }

    impl Drop for CancellationProbe {
        fn drop(&mut self) {
            if !self.completed.load(Ordering::Acquire) {
                self.cancelled.store(true, Ordering::Release);
            }
        }
    }

    fn profile(uid: &str) -> PrfItem {
        PrfItem {
            uid: Some(uid.into()),
            ..PrfItem::default()
        }
    }

    #[tokio::test]
    async fn committing_profile_switch_preserves_profiles_added_after_draft_creation() -> anyhow::Result<()> {
        let profiles = Draft::new(IProfiles {
            current: Some("a".into()),
            items: Some(vec![profile("a"), profile("b")]),
        });
        profiles.edit_draft(|draft| draft.patch_current(Some(&"b".into())));
        profiles
            .with_data_modify(|mut committed| async move {
                committed.items.get_or_insert_with(Vec::new).push(profile("new"));
                Ok::<_, clash_verge_draft::DraftConflict>((committed, ()))
            })
            .await?;

        commit_current_profile(&profiles, Some("b".into())).await?;

        let committed = profiles.data_arc();
        assert_eq!(committed.current.as_deref(), Some("b"));
        assert!(committed.get_item("new").is_ok());
        Ok(())
    }

    #[tokio::test(start_paused = true)]
    async fn profile_config_update_runs_past_former_deadline_without_cancellation() -> anyhow::Result<()> {
        let update_started = Arc::new(Barrier::new(2));
        let release_update = Arc::new(Barrier::new(2));
        let update_cancelled = Arc::new(AtomicBool::new(false));
        let update_completed = Arc::new(AtomicBool::new(false));

        let mut update = Box::pin(run_profile_config_update_transition({
            let update_started = Arc::clone(&update_started);
            let release_update = Arc::clone(&release_update);
            let update_cancelled = Arc::clone(&update_cancelled);
            let update_completed = Arc::clone(&update_completed);
            move || async move {
                let _probe = CancellationProbe {
                    cancelled: update_cancelled,
                    completed: Arc::clone(&update_completed),
                };
                update_started.wait().await;
                release_update.wait().await;
                update_completed.store(true, Ordering::Release);
                Ok(ValidationOutcome::Valid)
            }
        }));

        assert!(matches!(futures::poll!(update.as_mut()), Poll::Pending));
        update_started.wait().await;
        tokio::time::advance(Duration::from_secs(31)).await;

        assert!(matches!(futures::poll!(update.as_mut()), Poll::Pending));
        assert!(!update_cancelled.load(Ordering::Acquire));

        release_update.wait().await;
        assert!(update.await?.is_valid());
        assert!(update_completed.load(Ordering::Acquire));
        assert!(!update_cancelled.load(Ordering::Acquire));
        Ok(())
    }
}
