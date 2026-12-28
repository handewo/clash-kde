// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The core's API as the UI calls it.
//!
//! Clash Verge Rev's webview sent these requests to the core itself, through
//! the JS side of its mihomo plugin. They are commands here like all the
//! others, and the frames of the core's websockets reach the UI as events.

use super::CmdResult;
use crate::command_error::CommandFailure;
use crate::core::handle::Handle;
use crate::ports::events;
use crate::runtime::AsyncHandler;
use mihomo_client::models::{BaseConfig, LogLevel, ProxyDelay, RuleProviders, Rules, WsConnectionId};
use mihomo_client::{StreamEvent, StreamSpec};
use serde_json::json;
use std::time::Duration;

/// Event name of a batch of frames from a stream; the payload is
/// [`StreamFrames`].
pub const STREAM_MESSAGE_EVENT: &str = "clash://stream-message";
/// Event name of the end of a stream; the payload is [`StreamClosed`].
pub const STREAM_CLOSED_EVENT: &str = "clash://stream-closed";

/// Frames of one stream, collected over a short time.
#[derive(serde::Serialize)]
pub struct StreamFrames {
    pub id: WsConnectionId,
    /// Each frame as the core sent it, parsed; text that is not JSON is passed on as a string.
    pub data: Vec<serde_json::Value>,
}

/// Why a stream ended.
#[derive(serde::Serialize)]
pub struct StreamClosed {
    pub id: WsConnectionId,
    /// Set when the core's websocket ended with an error.
    pub reason: Option<String>,
}

/// How long frames are collected before they are sent, so that a burst of
/// log lines is a few events rather than hundreds.
const FRAME_BATCH_WINDOW: Duration = Duration::from_millis(50);

/// The websockets the core offers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Deserialize)]
pub enum StreamKind {
    /// `/traffic`: upload and download rates.
    Traffic,
    /// `/memory`: the core's memory use.
    Memory,
    /// `/connections`: every open connection.
    Connections,
    /// `/connections`, reduced to a count.
    ConnectionsCount,
    /// `/logs`: one entry per frame, at `level` and above.
    Logs,
}

pub async fn mihomo_get_version() -> CmdResult<mihomo_client::models::MihomoVersion> {
    Handle::mihomo().get_version().await.map_err(failure)
}

pub async fn mihomo_get_base_config() -> CmdResult<BaseConfig> {
    Handle::mihomo().get_base_config().await.map_err(failure)
}

pub async fn mihomo_get_rules() -> CmdResult<Rules> {
    Handle::mihomo().get_rules().await.map_err(failure)
}

pub async fn mihomo_get_rule_providers() -> CmdResult<RuleProviders> {
    Handle::mihomo().get_rule_providers().await.map_err(failure)
}

pub async fn mihomo_update_geo() -> CmdResult<()> {
    // The core updates only the databases the running configuration has loaded, and it exits
    // when its update comes to open one that is gone: what the application ships is brought back first.
    crate::feat::geodata::restore_missing()
        .await
        .map_err(|error| crate::command_error::proxy_aware_error(&error))?;
    Handle::mihomo().update_geo().await.map_err(failure)
}

pub async fn mihomo_update_proxy_provider(provider_name: String) -> CmdResult<()> {
    Handle::mihomo()
        .update_proxy_provider(&provider_name)
        .await
        .map_err(failure)
}

pub async fn mihomo_update_rule_provider(provider_name: String) -> CmdResult<()> {
    Handle::mihomo()
        .update_rule_provider(&provider_name)
        .await
        .map_err(failure)
}

pub async fn mihomo_close_connection(connection_id: String) -> CmdResult<()> {
    Handle::mihomo().close_connection(&connection_id).await.map_err(failure)
}

pub async fn mihomo_close_all_connections() -> CmdResult<()> {
    Handle::mihomo().close_all_connections().await.map_err(failure)
}

pub async fn mihomo_select_node_for_group(group_name: String, node: String) -> CmdResult<()> {
    Handle::mihomo()
        .select_node_for_group(&group_name, &node)
        .await
        .map_err(failure)
}

/// Measures a proxy's delay. A proxy that did not answer in time is a delay of
/// 0, not an error (the core's own convention).
pub async fn mihomo_delay_proxy_by_name(proxy_name: String, test_url: String, timeout: u32) -> CmdResult<ProxyDelay> {
    Handle::mihomo()
        .delay_proxy_by_name(&proxy_name, &test_url, timeout)
        .await
        .map_err(failure)
}

pub async fn mihomo_healthcheck_node_in_provider(
    provider_name: String,
    proxy_name: String,
    test_url: String,
    timeout: u32,
) -> CmdResult<ProxyDelay> {
    Handle::mihomo()
        .healthcheck_node_in_provider(&provider_name, &proxy_name, &test_url, timeout)
        .await
        .map_err(failure)
}

/// Starts reading one of the core's websockets and returns its id.
///
/// The frames arrive as `clash://stream-message` events until the stream ends
/// with a `clash://stream-closed` event or [`mihomo_stream_close`] is called.
pub async fn mihomo_stream_open(kind: StreamKind, level: Option<LogLevel>) -> CmdResult<WsConnectionId> {
    let spec = match kind {
        StreamKind::Traffic => StreamSpec::Traffic,
        StreamKind::Memory => StreamSpec::Memory,
        StreamKind::Connections => StreamSpec::Connections,
        StreamKind::ConnectionsCount => StreamSpec::ConnectionsCount,
        StreamKind::Logs => StreamSpec::Logs {
            level: level.unwrap_or_default(),
        },
    };
    let mut subscription = Handle::mihomo().subscribe(spec).await.map_err(failure)?;
    let id = subscription.id();

    AsyncHandler::spawn(move || async move {
        let mut batch: Vec<serde_json::Value> = Vec::new();
        let window = tokio::time::sleep(FRAME_BATCH_WINDOW);
        tokio::pin!(window);
        loop {
            tokio::select! {
                event = subscription.recv() => {
                    let event = match event {
                        Some(event) => event,
                        // The reader is gone without saying why.
                        None => StreamEvent::Closed(None),
                    };
                    match event {
                        StreamEvent::Text(text) => {
                            batch.push(serde_json::from_str(&text).unwrap_or_else(|_| json!(text)));
                            if window.is_elapsed() {
                                send_frames(id, &mut batch);
                                window.as_mut().reset(tokio::time::Instant::now() + FRAME_BATCH_WINDOW);
                            }
                        }
                        StreamEvent::Closed(reason) => {
                            send_frames(id, &mut batch);
                            events().emit(STREAM_CLOSED_EVENT, json!(StreamClosed { id, reason }));
                            break;
                        }
                    }
                }
                _ = &mut window => {
                    send_frames(id, &mut batch);
                    window.as_mut().reset(tokio::time::Instant::now() + FRAME_BATCH_WINDOW);
                }
            }
        }
    });

    Ok(id)
}

/// Stops a stream; its last event is `clash://stream-closed`.
pub async fn mihomo_stream_close(id: WsConnectionId) -> CmdResult<()> {
    Handle::mihomo().disconnect(id, None).await.map_err(failure)
}

/// Stops every stream and returns how many there were.
pub fn mihomo_clear_streams() -> CmdResult<usize> {
    Ok(Handle::mihomo().clear_all_ws_connections())
}

fn send_frames(id: WsConnectionId, batch: &mut Vec<serde_json::Value>) {
    if batch.is_empty() {
        return;
    }
    events().emit(
        STREAM_MESSAGE_EVENT,
        json!(StreamFrames {
            id,
            data: std::mem::take(batch),
        }),
    );
}

fn failure(error: mihomo_client::Error) -> CommandFailure {
    CommandFailure::plain(format!("{error}"))
}
