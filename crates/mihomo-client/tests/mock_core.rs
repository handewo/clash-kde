// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The client against a stand-in for the core.
//!
//! The stand-in listens on a unix socket, answers the REST endpoints with fixed
//! JSON and performs real websocket handshakes, so both transports are exercised
//! without a mihomo binary. Each test starts its own.

// A test stops at the first thing that is not as it expected.
#![allow(clippy::expect_used, clippy::panic, clippy::unwrap_used)]

use std::path::PathBuf;
use std::pin::Pin;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::task::{Context, Poll};
use std::time::Duration;

use futures_util::{SinkExt, StreamExt};
use mihomo_client::models::{ClashMode, LogLevel, ProxyType, Traffic};
use mihomo_client::{
    DEFAULT_REQUEST_TIMEOUT, Error, Mihomo, MihomoContext, Protocol, StreamEvent, StreamSpec, Subscription,
};
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, ReadBuf};
use tokio::net::{UnixListener, UnixStream};
use tokio_tungstenite::WebSocketStream;
use tokio_tungstenite::tungstenite::Message;

const VERSION: &str = r#"{"meta":true,"version":"test-1.0"}"#;
const PROXIES: &str = r#"{"proxies":{
    "DIRECT":{"name":"DIRECT","alive":true,"type":"Direct","udp":true,"history":[]},
    "Node A":{"name":"Node A","alive":true,"type":"Shadowsocks","udp":true,
              "history":[{"time":"2026-01-01T00:00:00Z","delay":42}]},
    "Group":{"name":"Group","alive":true,"type":"Selector","udp":true,"now":"Node A","all":["Node A","DIRECT"]},
    "Odd":{"name":"Odd","alive":true,"type":"SomethingNew","udp":false,"history":[]}
}}"#;
const RULES: &str = r#"{"rules":[{"type":"DomainSuffix","payload":"example.com","proxy":"DIRECT"}]}"#;
const CONFIG: &str = r#"{"mode":"rule","mixed-port":7897,"allow-lan":false}"#;
const NOT_FOUND: &str = r#"{"message":"not found"}"#;

/// How long to wait for something the stand-in should have logged.
const LOG_TIMEOUT: Duration = Duration::from_secs(2);

/// What the stand-in does on a websocket.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Script {
    /// Three frames, spaced out, then the core closes the stream.
    Paced,
    /// `n` frames at once, then the core closes the stream.
    Burst(usize),
    /// The handshake, then silence until the client closes the stream.
    Silent,
}

/// A stand-in for the core, with a record of what it was asked.
struct MockCore {
    socket_path: PathBuf,
    shared: Arc<Shared>,
}

struct Shared {
    /// `"METHOD path?query"` per request; `"ws <path>"` per websocket.
    log: Mutex<Vec<String>>,
    /// The JSON bodies of `PUT /proxies/...` requests.
    selections: Mutex<Vec<String>>,
    script: Mutex<Script>,
}

static NEXT_ID: AtomicUsize = AtomicUsize::new(0);

impl MockCore {
    fn start() -> Self {
        let id = NEXT_ID.fetch_add(1, Ordering::Relaxed);
        let socket_path = std::env::temp_dir().join(format!("mihomo-client-{}-{id}.sock", std::process::id()));
        let _ = std::fs::remove_file(&socket_path);
        let listener = UnixListener::bind(&socket_path).expect("the stand-in listens");
        let shared = Arc::new(Shared {
            log: Mutex::new(Vec::new()),
            selections: Mutex::new(Vec::new()),
            script: Mutex::new(Script::Paced),
        });
        tokio::spawn(serve(listener, Arc::clone(&shared)));
        Self { socket_path, shared }
    }

    fn set_script(&self, script: Script) {
        *self.shared.script.lock().unwrap() = script;
    }

    fn client(&self) -> Mihomo {
        let path = self.socket_path.to_string_lossy().into_owned();
        let client = MihomoContext::build_client(&Protocol::LocalSocket, Some(&path)).expect("the client builds");
        Mihomo::new(MihomoContext::new(
            Protocol::LocalSocket,
            None,
            None,
            None,
            Some(path),
            DEFAULT_REQUEST_TIMEOUT,
            client,
        ))
    }

    fn log(&self) -> Vec<String> {
        self.shared.log.lock().unwrap().clone()
    }

    fn selections(&self) -> Vec<String> {
        self.shared.selections.lock().unwrap().clone()
    }

    /// Waits until `entry` is in the log.
    async fn await_log(&self, entry: &str) {
        let deadline = tokio::time::Instant::now() + LOG_TIMEOUT;
        while tokio::time::Instant::now() < deadline {
            if self.log().iter().any(|line| line == entry) {
                return;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        panic!("{entry:?} never reached the stand-in; log: {:?}", self.log());
    }
}

impl Drop for MockCore {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.socket_path);
    }
}

async fn serve(listener: UnixListener, shared: Arc<Shared>) {
    while let Ok((stream, _)) = listener.accept().await {
        tokio::spawn(handle(stream, Arc::clone(&shared)));
    }
}

/// A request head that has already been read, in front of the stream it came
/// from: the websocket handshake has to see it again.
struct HeadThenStream {
    head: std::io::Cursor<Vec<u8>>,
    inner: UnixStream,
}

impl AsyncRead for HeadThenStream {
    fn poll_read(mut self: Pin<&mut Self>, cx: &mut Context<'_>, buf: &mut ReadBuf<'_>) -> Poll<std::io::Result<()>> {
        let position = self.head.position() as usize;
        let rest = &self.head.get_ref()[position..];
        if !rest.is_empty() {
            let length = rest.len().min(buf.remaining());
            buf.put_slice(&rest[..length]);
            self.head.set_position((position + length) as u64);
            return Poll::Ready(Ok(()));
        }
        Pin::new(&mut self.inner).poll_read(cx, buf)
    }
}

impl AsyncWrite for HeadThenStream {
    fn poll_write(self: Pin<&mut Self>, cx: &mut Context<'_>, buf: &[u8]) -> Poll<std::io::Result<usize>> {
        Pin::new(&mut self.get_mut().inner).poll_write(cx, buf)
    }

    fn poll_flush(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<std::io::Result<()>> {
        Pin::new(&mut self.get_mut().inner).poll_flush(cx)
    }

    fn poll_shutdown(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<std::io::Result<()>> {
        Pin::new(&mut self.get_mut().inner).poll_shutdown(cx)
    }
}

/// Reads a request head up to its blank line.
async fn read_head(stream: &mut UnixStream) -> std::io::Result<Vec<u8>> {
    let mut head = Vec::new();
    let mut byte = [0u8];
    while !head.ends_with(b"\r\n\r\n") {
        if stream.read(&mut byte).await? == 0 {
            break;
        }
        head.push(byte[0]);
    }
    Ok(head)
}

async fn handle(mut stream: UnixStream, shared: Arc<Shared>) -> std::io::Result<()> {
    let head = read_head(&mut stream).await?;
    let text = String::from_utf8_lossy(&head).into_owned();
    let mut lines = text.lines();
    let mut request = lines.next().unwrap_or_default().split_whitespace();
    let method = request.next().unwrap_or_default().to_owned();
    let target = request.next().unwrap_or_default().to_owned();
    let (path, query) = target
        .split_once('?')
        .map_or((target.as_str(), None), |(path, query)| (path, Some(query)));

    let length: usize = lines
        .filter_map(|line| line.split_once(':'))
        .find(|(name, _)| name.eq_ignore_ascii_case("content-length"))
        .and_then(|(_, value)| value.trim().parse().ok())
        .unwrap_or(0);
    let mut body = vec![0u8; length];
    stream.read_exact(&mut body).await?;

    shared.log.lock().unwrap().push(format!("{method} {target}"));

    let segments: Vec<&str> = path.trim_matches('/').split('/').collect();
    let (status, reason, response): (u16, &str, &str) = match (method.as_str(), segments.as_slice()) {
        ("GET", ["version"]) => (200, "OK", VERSION),
        ("GET", ["proxies"]) => (200, "OK", PROXIES),
        ("GET", ["proxies", "slow", "delay"]) => (504, "Gateway Timeout", r#"{"message":"Timeout"}"#),
        ("GET", ["proxies", _, "delay"]) => (200, "OK", r#"{"delay":42,"meanDelay":42}"#),
        ("PUT", ["proxies", _]) => {
            shared
                .selections
                .lock()
                .unwrap()
                .push(String::from_utf8_lossy(&body).into_owned());
            (204, "No Content", "")
        }
        ("GET", ["rules"]) => (200, "OK", RULES),
        ("GET", ["providers", "rules"]) => (200, "OK", r#"{"providers":{}}"#),
        ("GET", ["configs"]) => (200, "OK", CONFIG),
        ("PATCH" | "PUT", ["configs"]) | ("POST", ["restart"]) => (204, "No Content", ""),
        ("DELETE", ["connections"]) | ("DELETE", ["connections", _]) => (204, "No Content", ""),
        ("GET", ["connections" | "traffic" | "memory" | "logs"]) => {
            return handshake(stream, head, path, target.clone(), query, &shared).await;
        }
        _ => (404, "Not Found", NOT_FOUND),
    };
    respond(&mut stream, status, reason, response).await
}

async fn handshake(
    stream: UnixStream,
    head: Vec<u8>,
    path: &str,
    target: String,
    query: Option<&str>,
    shared: &Shared,
) -> std::io::Result<()> {
    let stream = HeadThenStream {
        head: std::io::Cursor::new(head),
        inner: stream,
    };
    let Ok(mut websocket) = tokio_tungstenite::accept_async(stream).await else {
        return Ok(());
    };
    shared.log.lock().unwrap().push(format!("ws {target}"));
    run_script(&mut websocket, path, query, shared).await;
    Ok(())
}

async fn respond(stream: &mut UnixStream, status: u16, reason: &str, body: &str) -> std::io::Result<()> {
    let head = format!(
        "HTTP/1.1 {status} {reason}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
        body.len()
    );
    stream.write_all(head.as_bytes()).await?;
    stream.write_all(body.as_bytes()).await?;
    stream.shutdown().await
}

/// What the stand-in sends on an open websocket.
fn frame(path: &str, index: usize, query: Option<&str>) -> String {
    match path {
        "/traffic" => format!(r#"{{"up":{index},"down":{index},"upTotal":{index},"downTotal":{index}}}"#),
        "/memory" => format!(r#"{{"inuse":{index},"oslimit":0}}"#),
        "/logs" => {
            let level = query.unwrap_or_default().replace("level=", "");
            format!(r#"{{"type":"warning","payload":"frame {index} of {level}}}"#)
        }
        _ => {
            format!(r#"{{"downloadTotal":0,"uploadTotal":0,"connections":[{{"id":"a{index}"}},{{"id":"b{index}"}}]}}"#)
        }
    }
}

async fn send_frame(websocket: &mut WebSocketStream<HeadThenStream>, text: String) {
    let _ = websocket.send(Message::Text(text.into())).await;
}

async fn run_script(websocket: &mut WebSocketStream<HeadThenStream>, path: &str, query: Option<&str>, shared: &Shared) {
    // Copied out first: the lock must not be held across the awaits below.
    let script = *shared.script.lock().unwrap();
    match script {
        Script::Paced => {
            for index in 1..=3 {
                send_frame(websocket, frame(path, index, query)).await;
                tokio::time::sleep(Duration::from_millis(30)).await;
            }
            let _ = websocket.close(None).await;
        }
        Script::Burst(count) => {
            for index in 1..=count {
                send_frame(websocket, frame(path, index, query)).await;
            }
            let _ = websocket.close(None).await;
        }
        Script::Silent => {
            while let Some(Ok(message)) = websocket.next().await {
                if message.is_close() {
                    shared.log.lock().unwrap().push(format!("client closed {path}"));
                    break;
                }
            }
        }
    }
}

/// Collects what a subscription delivers until it ends.
async fn drain(subscription: &mut Subscription) -> Vec<StreamEvent> {
    let mut events = Vec::new();
    while let Some(event) = subscription.recv().await {
        events.push(event);
    }
    events
}

async fn subscribe(client: &Mihomo, spec: StreamSpec) -> Subscription {
    client.subscribe(spec).await.expect("the subscription opens")
}

/// Whether a `NotFound` error is anywhere in `error`'s chain of causes.
fn is_not_found(error: &Error) -> bool {
    let mut source = std::error::Error::source(error);
    while let Some(cause) = source {
        if cause
            .downcast_ref::<std::io::Error>()
            .is_some_and(|io| io.kind() == std::io::ErrorKind::NotFound)
        {
            return true;
        }
        source = cause.source();
    }
    false
}

#[tokio::test]
async fn reads_the_version() {
    let core = MockCore::start();
    let version = core.client().get_version().await.expect("the version is read");
    assert_eq!(version.version, "test-1.0");
    assert!(version.meta);
    assert!(core.log().iter().any(|line| line == "GET /version"), "{:?}", core.log());
}

#[tokio::test]
async fn lists_proxies_including_types_the_client_does_not_know() {
    let core = MockCore::start();
    let proxies = core.client().get_proxies().await.expect("the proxies are read");
    let group = &proxies.proxies["Group"];
    assert_eq!(group.proxy_type, ProxyType::Selector);
    assert_eq!(group.now.as_deref(), Some("Node A"));
    assert_eq!(proxies.proxies["Node A"].history[0].delay, 42);
    assert!(
        matches!(&proxies.proxies["Odd"].proxy_type, ProxyType::Unknown(name) if name == "SomethingNew"),
        "{:?}",
        proxies.proxies["Odd"].proxy_type
    );
}

#[tokio::test]
async fn a_failed_request_carries_the_core_s_message() {
    let core = MockCore::start();
    let error = core
        .client()
        .get_proxy_by_name("missing")
        .await
        .expect_err("an unknown proxy is an error");
    assert!(
        matches!(&error, Error::FailedResponse(message) if message == "not found"),
        "{error:?}"
    );
}

#[tokio::test]
async fn a_delay_is_read_with_the_url_and_timeout_that_were_asked_for() {
    let core = MockCore::start();
    let delay = core
        .client()
        .delay_proxy_by_name("Node A", "http://example.com", 1000)
        .await
        .expect("the delay is read");
    assert_eq!(delay.delay, 42);
    assert!(
        core.log()
            .iter()
            .any(|line| line.starts_with("GET /proxies/Node%20A/delay?timeout=1000&url=")),
        "{:?}",
        core.log()
    );
}

#[tokio::test]
async fn a_timed_out_delay_test_is_a_zero_delay() {
    let core = MockCore::start();
    let delay = core
        .client()
        .delay_proxy_by_name("slow", "http://example.com", 1000)
        .await
        .expect("a timeout is not an error");
    assert_eq!(delay.delay, 0);
}

#[tokio::test]
async fn selects_a_node_with_the_group_in_the_path() {
    let core = MockCore::start();
    core.client()
        .select_node_for_group("Group A", "Node B")
        .await
        .expect("the node is selected");
    assert!(
        core.log().iter().any(|line| line == "PUT /proxies/Group%20A"),
        "{:?}",
        core.log()
    );
    assert_eq!(core.selections(), [r#"{"name":"Node B"}"#]);
}

#[tokio::test]
async fn reads_rules_and_the_running_config() {
    let core = MockCore::start();
    let client = core.client();
    let rules = client.get_rules().await.expect("the rules are read");
    assert_eq!(rules.rules[0].payload, "example.com");
    let config = client.get_base_config().await.expect("the config is read");
    assert_eq!(config.mode, ClashMode::Rule);
}

#[tokio::test]
async fn traffic_frames_arrive_in_order_and_then_the_end() {
    let core = MockCore::start();
    let client = core.client();
    let mut subscription = subscribe(&client, StreamSpec::Traffic).await;
    let events = drain(&mut subscription).await;
    let texts: Vec<String> = events
        .iter()
        .filter_map(|event| match event {
            StreamEvent::Text(text) => Some(text.clone()),
            StreamEvent::Closed(_) => None,
        })
        .collect();
    assert_eq!(texts.len(), 3, "{events:?}");
    let first: Traffic = serde_json::from_str(&texts[0]).expect("a traffic frame");
    assert_eq!((first.up, first.down, first.up_total), (1, 1, 1));
    assert_eq!(events.last(), Some(&StreamEvent::Closed(None)));
    // The end is final.
    assert_eq!(subscription.recv().await, None);
}

#[tokio::test]
async fn logs_are_asked_for_at_a_level() {
    let core = MockCore::start();
    let client = core.client();
    let mut subscription = subscribe(
        &client,
        StreamSpec::Logs {
            level: LogLevel::WARNING,
        },
    )
    .await;
    let StreamEvent::Text(first) = subscription.recv().await.expect("a frame") else {
        panic!("the first event is a frame");
    };
    assert!(first.contains("frame 1 of warning"), "{first}");
}

#[tokio::test]
async fn a_connection_count_is_reduced_to_a_number() {
    let core = MockCore::start();
    let client = core.client();
    core.set_script(Script::Burst(1));
    let mut subscription = subscribe(&client, StreamSpec::ConnectionsCount).await;
    let StreamEvent::Text(first) = subscription.recv().await.expect("a frame") else {
        panic!("the first event is a frame");
    };
    assert_eq!(first, r#"{"count":2}"#);
}

#[tokio::test]
async fn a_slow_reader_keeps_the_newest_frames_and_still_sees_the_end() {
    let core = MockCore::start();
    let client = core.client();
    core.set_script(Script::Burst(20));
    let mut subscription = subscribe(&client, StreamSpec::Traffic).await;
    // Long enough for all twenty frames to arrive.
    tokio::time::sleep(Duration::from_millis(300)).await;
    let events = drain(&mut subscription).await;
    let frames: Vec<u64> = events
        .iter()
        .filter_map(|event| match event {
            StreamEvent::Text(text) => serde_json::from_str::<Traffic>(text).ok().map(|traffic| traffic.up),
            StreamEvent::Closed(_) => None,
        })
        .collect();
    assert_eq!(frames, (13..=20).collect::<Vec<_>>(), "{events:?}");
    assert_eq!(events.last(), Some(&StreamEvent::Closed(None)));
}

#[tokio::test]
async fn disconnect_closes_the_websocket() {
    let core = MockCore::start();
    core.set_script(Script::Silent);
    let client = core.client();
    let subscription = subscribe(&client, StreamSpec::Memory).await;
    core.await_log("ws /memory").await;
    assert_eq!(client.open_websockets(), 1);

    client
        .disconnect(subscription.id(), None)
        .await
        .expect("the websocket closes");
    core.await_log("client closed /memory").await;
}

#[tokio::test]
async fn dropping_a_subscription_closes_the_websocket() {
    let core = MockCore::start();
    core.set_script(Script::Silent);
    let client = core.client();
    let subscription = subscribe(&client, StreamSpec::Memory).await;
    core.await_log("ws /memory").await;

    drop(subscription);
    core.await_log("client closed /memory").await;
}

#[tokio::test]
async fn clearing_closes_every_websocket() {
    let core = MockCore::start();
    core.set_script(Script::Silent);
    let client = core.client();
    let mut first = subscribe(&client, StreamSpec::Memory).await;
    let mut second = subscribe(&client, StreamSpec::Traffic).await;
    core.await_log("ws /traffic").await;
    assert_eq!(client.open_websockets(), 2);

    assert_eq!(client.clear_all_ws_connections(), 2);
    assert_eq!(client.open_websockets(), 0);
    core.await_log("client closed /traffic").await;

    // Both readers must be released, not just unplugged: a subscriber that is
    // waiting for its next frame would otherwise wait forever.
    for subscription in [&mut first, &mut second] {
        let next = tokio::time::timeout(LOG_TIMEOUT, subscription.recv())
            .await
            .expect("the subscription ends after it was cleared");
        assert_eq!(next, Some(StreamEvent::Closed(None)));
        assert_eq!(subscription.recv().await, None);
    }
}

#[tokio::test]
async fn a_missing_socket_is_reported_as_not_found() {
    let path = std::env::temp_dir().join("mihomo-client-does-not-exist.sock");
    let _ = std::fs::remove_file(&path);
    let path = path.to_string_lossy().into_owned();
    let client = MihomoContext::build_client(&Protocol::LocalSocket, Some(&path)).expect("the client builds");
    let client = Mihomo::new(MihomoContext::new(
        Protocol::LocalSocket,
        None,
        None,
        None,
        Some(path),
        DEFAULT_REQUEST_TIMEOUT,
        client,
    ));

    // Requests go through the HTTP client, which reports the missing socket as
    // the cause of its own error.
    let error = client.get_version().await.expect_err("no core there");
    assert!(is_not_found(&error), "{error:?}");
}
