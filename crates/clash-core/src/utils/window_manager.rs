// Ported from Clash Verge Rev, `src-tauri/src/utils/window_manager.rs` (GPL-3.0-only).
//
// The decisions are upstream's. The window itself is not: upstream called
// Tauri's window here, and this goes through the `window` port instead.

//! What to do with the main window, and when to leave it alone.

use crate::ports::{BoxFuture, WindowOperationResult, WindowState, window};
use clash_verge_limiter::Limiter;
use clash_verge_logging::{Type, logging};
use std::sync::LazyLock;
use std::time::Duration;

const WINDOW_OPERATION_DEBOUNCE_MS: u64 = 625;
static WINDOW_OPERATION_LIMITER: LazyLock<Limiter> = LazyLock::new(|| {
    Limiter::new(
        Duration::from_millis(WINDOW_OPERATION_DEBOUNCE_MS),
        clash_verge_limiter::SystemClock,
    )
});

fn should_handle_window_operation() -> bool {
    let allow = WINDOW_OPERATION_LIMITER.check();
    if !allow {
        logging!(debug, Type::Window, "window operation rate limited");
    }
    allow
}

pub struct WindowManager;

impl WindowManager {
    pub fn get_main_window_state() -> WindowState {
        window().state()
    }

    pub async fn show_main_window() -> WindowOperationResult {
        if !should_handle_window_operation() {
            return WindowOperationResult::NoAction;
        }

        logging!(debug, Type::Window, "开始智能显示主窗口");
        logging!(debug, Type::Window, "{}", Self::get_window_status_info());

        let current_state = Self::get_main_window_state();

        match current_state {
            WindowState::NotExist => {
                logging!(debug, Type::Window, "窗口不存在，创建新窗口");
                if Self::create_window(true).await {
                    logging!(debug, Type::Window, "窗口创建成功");
                    tokio::time::sleep(Duration::from_millis(50)).await;
                    WindowOperationResult::Created
                } else {
                    logging!(warn, Type::Window, "窗口创建失败");
                    WindowOperationResult::Failed
                }
            }
            WindowState::VisibleFocused => {
                logging!(debug, Type::Window, "窗口已经可见且有焦点，无需操作");
                WindowOperationResult::NoAction
            }
            WindowState::VisibleUnfocused | WindowState::Minimized | WindowState::Hidden => {
                if Self::get_main_window_state() == WindowState::VisibleFocused {
                    logging!(debug, Type::Window, "窗口在检查期间已变为可见和有焦点状态");
                    return WindowOperationResult::NoAction;
                }
                Self::activate_main_window()
            }
        }
    }

    pub async fn toggle_main_window() -> WindowOperationResult {
        if !should_handle_window_operation() {
            return WindowOperationResult::NoAction;
        }

        let state = Self::get_main_window_state();

        logging!(debug, Type::Window, "当前状态: {:?}", state);

        match state {
            WindowState::NotExist => Self::handle_not_exist_toggle().await,
            WindowState::VisibleFocused | WindowState::VisibleUnfocused => Self::hide_main_window(),
            WindowState::Minimized | WindowState::Hidden => Self::activate_main_window(),
        }
    }

    async fn handle_not_exist_toggle() -> WindowOperationResult {
        logging!(debug, Type::Window, "窗口不存在，将创建新窗口");
        if Self::create_window(true).await {
            WindowOperationResult::Created
        } else {
            WindowOperationResult::Failed
        }
    }

    /// Asks the UI to create the window, kept hidden until its content is
    /// ready (avoiding a flash of the wrong theme).
    pub fn create_window(should_create: bool) -> BoxFuture<bool> {
        Box::pin(async move {
            logging!(debug, Type::Window, "开始创建主窗口, should_create={should_create}");

            if !should_create {
                return false;
            }

            if window().create().await {
                logging!(info, Type::Window, "新窗口创建成功，等待前端渲染后显示");
                true
            } else {
                logging!(error, Type::Window, "新窗口创建失败");
                false
            }
        })
    }

    fn hide_main_window() -> WindowOperationResult {
        logging!(debug, Type::Window, "窗口可见，将隐藏窗口");
        match window().hide() {
            WindowOperationResult::Hidden => {
                logging!(info, Type::Window, "窗口已成功隐藏");
                WindowOperationResult::Hidden
            }
            result => {
                logging!(warn, Type::Window, "隐藏窗口失败: {result:?}");
                WindowOperationResult::Failed
            }
        }
    }

    fn activate_main_window() -> WindowOperationResult {
        logging!(debug, Type::Window, "窗口存在但被隐藏或最小化，将激活窗口");
        logging!(debug, Type::Window, "开始激活窗口");

        match window().activate() {
            WindowOperationResult::Shown => {
                logging!(info, Type::Window, "窗口激活成功");
                WindowOperationResult::Shown
            }
            result => {
                logging!(warn, Type::Window, "窗口激活部分失败: {result:?}");
                WindowOperationResult::Failed
            }
        }
    }

    fn get_window_status_info() -> String {
        let state = Self::get_main_window_state();

        format!("窗口状态: {state:?}")
    }
}
