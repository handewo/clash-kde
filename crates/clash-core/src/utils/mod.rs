pub mod dirs;
pub mod help;
pub mod init;
#[cfg(target_os = "linux")]
pub mod linux;
pub(crate) mod network;
pub use crate::core::notify::desktop as notification;
pub mod port;
pub mod qr;
pub mod scheme;
pub mod server;
pub mod sidecar;
pub mod singleton;
pub mod speed;
pub mod startup;
pub mod tmpl;
pub mod window_manager;
