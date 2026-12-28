// Ported from Clash Verge Rev, `src-tauri/src/feat/mod.rs` (GPL-3.0-only).

mod backup;
mod clash;
mod config;
mod core_upgrade;
mod dns;
mod effects;
mod executor;
pub(crate) mod geodata;
mod icon;
mod listener;
mod profile;
mod profile_switch;
mod proxy;
pub(crate) mod proxy_view;
mod subscription;
mod tun;
mod window;

// Re-export all functions from modules
pub use backup::*;
pub use clash::*;
pub use config::*;
pub use core_upgrade::*;
pub use dns::*;
pub use icon::*;
pub use listener::*;
pub use profile::*;
pub use profile_switch::switch_profile;
pub use proxy::*;
pub use subscription::update_profile;
pub use tun::*;
pub use window::*;
