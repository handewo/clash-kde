// Ported from Clash Verge Rev, `src-tauri/src/cmd/media_unlock_checker/mod.rs` (GPL-3.0-only).

//! Streaming & AI service region unlock checks.

pub use clash_verge_media_unlock::UnlockItem;

use crate::ports::events;
use reqwest::{Client, Proxy};
use serde_json::json;
use std::time::Duration;

/// Event emitted each time one service finishes during [`check_media_unlock`].
pub const UNLOCK_ITEM_EVENT: &str = "clash://unlock-item";

pub fn get_unlock_items() -> Vec<UnlockItem> {
    clash_verge_media_unlock::default_unlock_items()
}

async fn create_client() -> Result<Client, String> {
    let port = crate::config::MixedPort::effective().await;
    let proxy =
        Proxy::all(format!("http://127.0.0.1:{port}")).map_err(|error| format!("failed to build proxy: {error}"))?;

    Client::builder()
        .use_rustls_tls()
        .http1_only()
        .user_agent(
            "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36",
        )
        .danger_accept_invalid_certs(true)
        .danger_accept_invalid_hostnames(true)
        .tcp_keepalive(Duration::from_secs(60))
        .cookie_store(true)
        .proxy(proxy)
        .build()
        .map_err(|error| format!("failed to build HTTP client: {error}"))
}

pub async fn check_media_unlock() -> Result<Vec<UnlockItem>, String> {
    let client = create_client().await?;
    Ok(clash_verge_media_unlock::check_media_unlock(&client, |item| {
        events().emit(UNLOCK_ITEM_EVENT, json!(item));
    })
    .await)
}

pub async fn check_media_unlock_item(name: String) -> Result<UnlockItem, String> {
    let client = create_client().await?;
    clash_verge_media_unlock::check_media_unlock_item(&client, &name).await
}
