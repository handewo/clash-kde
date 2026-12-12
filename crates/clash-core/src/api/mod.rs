// Ported from Clash Verge Rev, `src-tauri/src/cmd/mod.rs` (GPL-3.0-only).

//! The command layer: what the UI can ask for.
//!
//! A command validates its input and calls into the backend; no code below
//! this layer imports it. [`dispatch`] looks a command up by name.

pub use crate::command_error::{
    CmdResult, CommandFailure, StringifyErr, WithErrorCode, coded_error, proxy_aware_coded_error, proxy_aware_error,
};

pub mod app;
pub mod backup;
pub mod clash;
mod dispatch;
pub mod listener;
pub mod media_unlock;
pub mod mihomo;
pub mod network;
pub mod profile;
pub mod proxy;
pub mod runtime;
pub mod save_profile;
pub mod service;
pub mod system;
pub mod tools;
pub mod types;
pub mod verge;
pub mod webdav;

pub use app::*;
pub use backup::*;
pub use clash::*;
pub use dispatch::{COMMANDS, dispatch};
pub use listener::*;
pub use media_unlock::*;
pub use mihomo::*;
pub use network::*;
pub use profile::*;
pub use proxy::*;
pub use runtime::*;
pub use save_profile::*;
pub use service::*;
pub use system::*;
pub use tools::*;
pub use verge::*;
pub use webdav::*;
