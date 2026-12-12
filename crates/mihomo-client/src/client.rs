// SPDX-FileCopyrightText: 2025 oomeow
// SPDX-FileContributor: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! The client for the core's REST and websocket API.
//!
//! Taken from tauri-plugin-mihomo @ 7e4fa8642cf6c394ed88b5a969420d8eab60087f
//! (`src/mihomo.rs`). The context handling and the REST methods are upstream's,
//! unchanged. What is different: the websocket subscriptions hand their frames
//! to a [`Subscription`] instead of a Tauri channel, and the three `upgrade*`
//! methods that reported through such a channel are gone.

// The REST surface is kept whole even where nothing calls a method yet.
#![allow(dead_code)]

use std::{
    collections::{HashMap, VecDeque},
    sync::{Arc, Mutex, RwLock},
    time::Duration,
};

use arc_swap::{ArcSwap, Guard};
use futures_util::StreamExt;
use http::{
    HeaderMap, HeaderValue,
    header::{AUTHORIZATION, CONTENT_TYPE, HOST},
};
use percent_encoding::{NON_ALPHANUMERIC, utf8_percent_encode};
use reqwest::{Method, RequestBuilder};
use serde_json::json;
use tokio::sync::Notify;
use tokio_tungstenite::{
    client_async, connect_async,
    tungstenite::{Message, client::IntoClientRequest, protocol::CloseFrame as ProtocolCloseFrame},
};

use crate::{
    DEFAULT_REQUEST_TIMEOUT, Error, PROVIDER_UPDATE_TIMEOUT, Result,
    models::{
        BaseConfig, Connections, ErrorResponse, Groups, LogLevel, MihomoVersion, Protocol, Proxies, Proxy, ProxyDelay,
        ProxyProvider, ProxyProviders, RuleProviders, Rules, WsConnectionId,
    },
    ret_failed_resp,
    stream::WsStream,
};

#[derive(Clone, Debug)]
pub struct MihomoContext {
    protocol: Protocol,
    external_host: Option<String>,
    external_port: Option<u16>,
    secret: Option<String>,
    socket_path: Option<String>,
    request_timeout: Duration,
    client: reqwest::Client,
}

impl MihomoContext {
    pub fn new(
        protocol: Protocol,
        external_host: Option<String>,
        external_port: Option<u16>,
        secret: Option<String>,
        socket_path: Option<String>,
        request_timeout: Duration,
        client: reqwest::Client,
    ) -> Self {
        Self {
            protocol,
            external_host,
            external_port,
            secret,
            socket_path,
            request_timeout,
            client,
        }
    }

    pub fn build_client(protocol: &Protocol, socket_path: Option<&str>) -> Result<reqwest::Client> {
        let mut builder = reqwest::ClientBuilder::new().no_proxy();
        match protocol {
            Protocol::Http => Ok(builder.build()?),
            Protocol::LocalSocket => {
                let Some(socket_path) = socket_path else {
                    return Err(Error::MissingPathParameter("socket_path".into()));
                };
                #[cfg(windows)]
                {
                    builder = builder.windows_named_pipe(socket_path);
                }
                #[cfg(unix)]
                {
                    builder = builder.unix_socket(socket_path);
                }
                Ok(builder.build()?)
            }
        }
    }

    #[inline]
    fn socket_path(&self) -> Result<&str> {
        self.socket_path.as_deref().ok_or_else(|| {
            Error::Io(std::io::Error::new(
                std::io::ErrorKind::InvalidInput,
                "missing socket path".to_string(),
            ))
        })
    }

    fn generate_request_url(&self, suffix_url: &str) -> Result<String> {
        let suffix_url = suffix_url.trim_start_matches("/");
        match self.protocol {
            Protocol::Http => {
                if let Some(host) = self.external_host.as_ref() {
                    let port = self.external_port.unwrap_or(9090);
                    Ok(format!("http://{host}:{port}/{suffix_url}"))
                } else {
                    Err(Error::MissingPathParameter("external_host".into()))
                }
            }
            Protocol::LocalSocket => Ok(format!("http://localhost/{suffix_url}")),
        }
    }

    fn generate_req_headers(&self) -> Result<HeaderMap<HeaderValue>> {
        let mut headers = HeaderMap::new();
        headers.insert(HOST, HeaderValue::from_str("localhost")?);
        headers.insert(CONTENT_TYPE, HeaderValue::from_str("application/json")?);
        if matches!(self.protocol, Protocol::Http)
            && let Some(secret) = &self.secret
        {
            let auth_value = HeaderValue::from_str(&format!("Bearer {secret}"))?;
            headers.insert(AUTHORIZATION, auth_value);
        }
        Ok(headers)
    }

    pub fn build_request(&self, method: Method, suffix_url: &str) -> Result<RequestBuilder> {
        let url = self.generate_request_url(suffix_url)?;
        let headers = self.generate_req_headers()?;
        let request = match method {
            Method::POST => self.client.post(url),
            Method::GET => self.client.get(url),
            Method::PUT => self.client.put(url),
            Method::PATCH => self.client.patch(url),
            Method::DELETE => self.client.delete(url),
            _ => {
                let method_str = method.as_str().to_string();
                log::error!("method not supported: {method_str}");
                return Err(Error::MethodNotSupported(method_str));
            }
        };
        Ok(request.headers(headers).timeout(self.request_timeout))
    }

    fn get_websocket_url(&self, suffix_url: &str, queries: Option<Vec<(&str, &str)>>) -> Result<String> {
        let suffix_url = suffix_url.trim_start_matches("/");
        match self.protocol {
            Protocol::Http => {
                if let Some(host) = self.external_host.as_ref() {
                    let port = self.external_port.unwrap_or(9090);
                    let secret = self.secret.as_deref().unwrap_or_default();
                    let secret = utf8_percent_encode(secret, NON_ALPHANUMERIC);
                    let mut ws_url = format!("ws://{host}:{port}/{suffix_url}?token={secret}");
                    if let Some(queries) = queries {
                        queries.iter().for_each(|(k, v)| {
                            ws_url.push_str(format!("&{k}={v}").as_str());
                        });
                    }
                    Ok(ws_url)
                } else {
                    Err(Error::MissingPathParameter("external_host".into()))
                }
            }
            Protocol::LocalSocket => {
                let mut ws_url = format!("ws://localhost/{suffix_url}");
                if let Some(queries) = queries {
                    queries.iter().enumerate().for_each(|(index, (k, v))| {
                        if index == 0 {
                            ws_url.push_str(format!("?{k}={v}").as_str());
                        } else {
                            ws_url.push_str(format!("&{k}={v}").as_str());
                        }
                    });
                }
                Ok(ws_url)
            }
        }
    }
}

pub struct Mihomo {
    ctx: ArcSwap<MihomoContext>,
    pub connection_manager: ConnectionManager,
}

impl Mihomo {
    pub fn new(ctx: MihomoContext) -> Self {
        Self {
            ctx: ArcSwap::from_pointee(ctx),
            connection_manager: ConnectionManager::default(),
        }
    }

    pub fn load_ctx(&self) -> Guard<Arc<MihomoContext>> {
        self.ctx.load()
    }

    /// Atomically update the context snapshot via read-copy-update.
    ///
    /// Retries when a concurrent update lands in between, so no update is lost.
    fn update_ctx(&self, mut f: impl FnMut(&mut MihomoContext)) {
        self.ctx.rcu(|current| {
            let mut new_ctx = (**current).clone();
            f(&mut new_ctx);
            Arc::new(new_ctx)
        });
    }

    /// Atomically update the context snapshot via read-copy-update (fallible variant).
    ///
    /// The callback error is propagated and only successful mutations are published.
    fn try_update_ctx(&self, mut f: impl FnMut(&mut MihomoContext) -> Result<()>) -> Result<()> {
        loop {
            let current = self.ctx.load_full();
            let mut new_ctx = (*current).clone();
            f(&mut new_ctx)?;
            let prev = self.ctx.compare_and_swap(&current, Arc::new(new_ctx));
            if Arc::ptr_eq(&prev, &current) {
                return Ok(());
            }
        }
    }
}

impl Mihomo {
    pub fn update_protocol(&self, protocol: Protocol) -> Result<()> {
        self.try_update_ctx(|ctx| {
            ctx.protocol = protocol;
            ctx.client = MihomoContext::build_client(&ctx.protocol, ctx.socket_path.as_deref())?;
            Ok(())
        })
    }

    pub fn update_external_host(&self, host: Option<&str>) {
        self.update_ctx(|ctx| ctx.external_host = host.map(Into::into));
    }

    pub fn update_external_port(&self, port: Option<u16>) {
        self.update_ctx(|ctx| ctx.external_port = port);
    }

    pub fn update_secret(&self, secret: Option<&str>) {
        self.update_ctx(|ctx| ctx.secret = secret.map(Into::into));
    }

    pub fn update_socket_path<S: Into<String>>(&self, socket_path: S) -> Result<()> {
        let path = socket_path.into();
        self.try_update_ctx(|ctx| {
            ctx.socket_path = Some(path.clone());
            ctx.client = MihomoContext::build_client(&ctx.protocol, ctx.socket_path.as_deref())?;
            Ok(())
        })
    }

    /// Opens a websocket to the core.
    ///
    /// The core sends frames on its own schedule; they wait in the returned
    /// [`Subscription`] until it is read. If the reader falls behind, the
    /// oldest frames are dropped rather than the websocket blocked.
    pub async fn subscribe(&self, spec: StreamSpec) -> Result<Subscription> {
        let ctx = self.load_ctx();
        let id = uuid::Uuid::new_v4();
        let level = match &spec {
            StreamSpec::Logs { level } => Some(level.to_string()),
            _ => None,
        };
        let suffix = match &spec {
            StreamSpec::Logs { .. } => "/logs",
            StreamSpec::Traffic => "/traffic",
            StreamSpec::Memory => "/memory",
            StreamSpec::Connections | StreamSpec::ConnectionsCount => "/connections",
        };
        let queries = level.as_deref().map(|level| vec![("level", level)]);
        let url = ctx.get_websocket_url(suffix, queries)?;
        log::debug!("connecting to websocket {url}, id: {id}");

        let stream = match ctx.protocol {
            Protocol::Http => {
                let (ws_stream, _) = connect_async(url.into_client_request()?).await?;
                WsStream::from(ws_stream)
            }
            Protocol::LocalSocket => {
                let socket_path = ctx.socket_path()?;
                log::trace!("connecting over the local socket {socket_path}");
                let stream = crate::stream::connect_to_socket(socket_path).await?;
                let (ws_stream, _) = client_async(url.into_client_request()?, stream).await?;
                WsStream::from(ws_stream)
            }
        };

        let (writer, reader) = stream.split();
        let (sender, receiver) = Mailbox::new(QUEUE_CAPACITY);
        let cancel = self.connection_manager.insert(id, writer);
        let manager = self.connection_manager.clone();
        tokio::spawn(async move {
            read_stream(reader, spec, &sender, cancel).await;
            manager.remove(id);
        });

        Ok(Subscription {
            id,
            mailbox: receiver,
            manager: self.connection_manager.clone(),
        })
    }

    /// Closes a websocket.
    ///
    /// With `force_timeout`, a connection that has not acknowledged the close
    /// within that many milliseconds is dropped.
    pub async fn disconnect(&self, id: WsConnectionId, force_timeout: Option<u64>) -> Result<()> {
        log::debug!("disconnecting connection: {id}");
        // Ask for a close first, then stop the reader.
        {
            let Some(writer) = self.connection_manager.writer(id) else {
                log::debug!("connection not found: {id}");
                return Err(Error::ConnectionNotFound(id));
            };
            let close_message = Message::Close(Some(ProtocolCloseFrame {
                code: 1000.into(),
                reason: "Disconnected by client".into(),
            }));
            let _ = writer.lock().await.send(close_message).await;
        }

        if let Some(timeout) = force_timeout {
            log::trace!("force close after wait {timeout}ms");
            tokio::time::sleep(Duration::from_millis(timeout)).await;
            self.connection_manager.cancel(id);
        }
        log::debug!("close ws connection: {id} finished");
        Ok(())
    }

    /// Closes every websocket and returns how many there were.
    pub fn clear_all_ws_connections(&self) -> usize {
        log::debug!("closing all websocket connections");
        self.connection_manager.cancel_all()
    }

    /// How many websockets are open.
    pub fn open_websockets(&self) -> usize {
        self.connection_manager.len()
    }
}

/// A websocket the core offers.
#[derive(Debug)]
pub enum StreamSpec {
    /// `/traffic`: upload and download rates, about once a second.
    Traffic,
    /// `/memory`: the core's memory use, about once a second.
    Memory,
    /// `/connections`: every open connection, about once a second.
    Connections,
    /// `/connections` reduced to `{"count":N}`, for when only the number matters.
    ConnectionsCount,
    /// `/logs`: one entry per frame, at `level` and above.
    Logs { level: LogLevel },
}

/// What a [`Subscription`] delivers.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum StreamEvent {
    /// A text frame: the core's JSON, as it was sent.
    Text(String),
    /// The stream ended. `reason` is set when it ended with an error, with what
    /// the websocket library reported.
    Closed(Option<String>),
}

/// An open websocket. Dropping it closes the websocket.
#[derive(Debug)]
pub struct Subscription {
    id: WsConnectionId,
    mailbox: Mailbox,
    manager: ConnectionManager,
}

impl Drop for Subscription {
    /// Stops the reader now rather than at the next frame, and tells the core
    /// that the websocket is going away.
    fn drop(&mut self) {
        self.manager.close(self.id);
    }
}

impl Subscription {
    /// The id that [`Mihomo::disconnect`] takes.
    pub fn id(&self) -> WsConnectionId {
        self.id
    }

    /// Waits for the next frame. `None` once the stream ended and its last
    /// frame was read.
    pub async fn recv(&mut self) -> Option<StreamEvent> {
        self.mailbox.recv().await
    }
}

/// How many frames may wait for a slow reader before the oldest are dropped.
const QUEUE_CAPACITY: usize = 8;

/// Reads one websocket until it ends, forwarding its frames to a [`Mailbox`].
async fn read_stream(
    mut reader: crate::stream::WsReadKind,
    spec: StreamSpec,
    sender: &MailboxSender,
    mut cancel: tokio::sync::oneshot::Receiver<()>,
) {
    loop {
        tokio::select! {
            biased;
            _ = &mut cancel => {
                log::debug!("connection cancelled");
                // Whoever reads the subscription is waiting for this.
                let _ = sender.push(StreamEvent::Closed(None));
                break;
            }
            message = reader.next() => {
                let event = match message {
                    Some(Ok(Message::Text(text))) => {
                        let text = match spec {
                            StreamSpec::ConnectionsCount => connections_count_text(&text),
                            _ => text.to_string(),
                        };
                        StreamEvent::Text(text)
                    }
                    Some(Ok(Message::Close(_))) | None => {
                        log::debug!("connection ended");
                        StreamEvent::Closed(None)
                    }
                    Some(Ok(_)) => continue,
                    Some(Err(err)) => {
                        log::warn!("websocket error: {err}");
                        StreamEvent::Closed(Some(err.to_string()))
                    }
                };
                let ended = matches!(event, StreamEvent::Closed(_));
                // False once the reader of the subscription is gone.
                if !sender.push(event) {
                    log::debug!("subscription dropped, closing the websocket");
                    break;
                }
                if ended {
                    break;
                }
            }
        }
    }
}

#[derive(serde::Deserialize)]
struct ConnectionsCount {
    #[serde(default)]
    connections: Vec<serde::de::IgnoredAny>,
}

/// Reduces a `/connections` frame to its count.
///
/// A frame that does not parse is passed on as it is: the core's error frames
/// rely on that, and consumers match on their text.
fn connections_count_text(text: &str) -> String {
    match serde_json::from_str::<ConnectionsCount>(text) {
        Ok(count) => format!("{{\"count\":{}}}", count.connections.len()),
        Err(_) => text.to_owned(),
    }
}

/// The state a [`MailboxSender`] and its [`Mailbox`] share.
#[derive(Debug)]
struct MailboxInner {
    queue: VecDeque<StreamEvent>,
    capacity: usize,
    ended: bool,
    abandoned: bool,
}

/// The sending side of a [`Mailbox`], used from the websocket reader.
struct MailboxSender(Arc<Mutex<MailboxInner>>, Arc<Notify>);

/// The receiving side of a [`Mailbox`], held by a [`Subscription`].
#[derive(Debug)]
struct Mailbox(Arc<Mutex<MailboxInner>>, Arc<Notify>);

impl Mailbox {
    fn new(capacity: usize) -> (MailboxSender, Self) {
        let inner = Arc::new(Mutex::new(MailboxInner {
            queue: VecDeque::with_capacity(capacity),
            capacity,
            ended: false,
            abandoned: false,
        }));
        let ready = Arc::new(Notify::new());
        (
            MailboxSender(Arc::clone(&inner), Arc::clone(&ready)),
            Mailbox(inner, ready),
        )
    }

    async fn recv(&self) -> Option<StreamEvent> {
        loop {
            {
                let mut inner = self.lock();
                if let Some(event) = inner.queue.pop_front() {
                    return Some(event);
                }
                if inner.ended {
                    return None;
                }
            }
            self.1.notified().await;
        }
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, MailboxInner> {
        self.0.lock().unwrap_or_else(|error| error.into_inner())
    }
}

impl Drop for Mailbox {
    fn drop(&mut self) {
        self.lock().abandoned = true;
    }
}

impl MailboxSender {
    /// Queues `event`; false once the subscriber is gone.
    fn push(&self, event: StreamEvent) -> bool {
        {
            let mut inner = self.lock();
            if inner.abandoned {
                return false;
            }
            if matches!(event, StreamEvent::Closed(_)) {
                inner.ended = true;
            }
            // The end notification must not be the frame that is dropped.
            while inner.queue.len() >= inner.capacity && !matches!(event, StreamEvent::Closed(_)) {
                inner.queue.pop_front();
            }
            inner.queue.push_back(event);
        }
        self.1.notify_one();
        true
    }

    fn lock(&self) -> std::sync::MutexGuard<'_, MailboxInner> {
        self.0.lock().unwrap_or_else(|error| error.into_inner())
    }
}

/// The open websockets, by id.
#[derive(Clone, Default)]
pub struct ConnectionManager {
    connections: Arc<RwLock<HashMap<WsConnectionId, Connection>>>,
}

impl std::fmt::Debug for ConnectionManager {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("ConnectionManager").field("open", &self.len()).finish()
    }
}

struct Connection {
    writer: Arc<tokio::sync::Mutex<crate::stream::WsWriteKind>>,
    cancel: Option<tokio::sync::oneshot::Sender<()>>,
}

impl ConnectionManager {
    fn write(&self) -> std::sync::RwLockWriteGuard<'_, HashMap<WsConnectionId, Connection>> {
        self.connections.write().unwrap_or_else(|error| error.into_inner())
    }

    /// Registers `writer` and returns the receiver that stops its reader.
    fn insert(&self, id: WsConnectionId, writer: crate::stream::WsWriteKind) -> tokio::sync::oneshot::Receiver<()> {
        let (cancel, receiver) = tokio::sync::oneshot::channel();
        self.write().insert(
            id,
            Connection {
                writer: Arc::new(tokio::sync::Mutex::new(writer)),
                cancel: Some(cancel),
            },
        );
        receiver
    }

    /// How many connections are registered.
    fn len(&self) -> usize {
        self.connections.read().unwrap_or_else(|error| error.into_inner()).len()
    }

    /// Closes a connection: stops its reader and sends its close frame.
    fn close(&self, id: WsConnectionId) {
        let mut removed = self.write().remove(&id);
        if let Some(connection) = removed.as_mut() {
            ConnectionManager::shut(connection);
        }
    }

    fn writer(&self, id: WsConnectionId) -> Option<Arc<tokio::sync::Mutex<crate::stream::WsWriteKind>>> {
        self.connections
            .read()
            .unwrap_or_else(|error| error.into_inner())
            .get(&id)
            .map(|connection| Arc::clone(&connection.writer))
    }

    /// Forgets a connection; true if it was still registered.
    fn remove(&self, id: WsConnectionId) -> bool {
        self.write().remove(&id).is_some()
    }

    /// Stops a connection's reader without a close frame: for a core that did
    /// not answer the frame it was already sent.
    fn cancel(&self, id: WsConnectionId) {
        let mut removed = self.write().remove(&id);
        if let Some(connection) = removed.as_mut() {
            ConnectionManager::stop(connection);
        }
    }

    /// Closes every connection and returns how many there were.
    fn cancel_all(&self) -> usize {
        let mut connections: Vec<Connection> = self.write().drain().map(|(_, connection)| connection).collect();
        let count = connections.len();
        for connection in &mut connections {
            ConnectionManager::shut(connection);
        }
        count
    }

    /// Signals a connection's reader.
    ///
    /// The map's lock must not be held: the reader wakes on the same thread pool.
    fn stop(connection: &mut Connection) {
        if let Some(cancel) = connection.cancel.take() {
            let _ = cancel.send(());
        }
    }

    /// Stops a connection's reader and tells the core that its websocket ends.
    fn shut(connection: &mut Connection) {
        ConnectionManager::stop(connection);
        let writer = Arc::clone(&connection.writer);
        tokio::spawn(async move {
            let close = Message::Close(Some(ProtocolCloseFrame {
                code: 1000.into(),
                reason: "Disconnected by client".into(),
            }));
            let _ = writer.lock().await.send(close).await;
        });
    }
}

impl Mihomo {
    // clash api
    /// 获取 Mihomo 版本信息
    pub async fn get_version(&self) -> Result<MihomoVersion> {
        let response = self.load_ctx().build_request(Method::GET, "/version")?.send().await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("get mihomo version failed, {}", e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(response.json::<MihomoVersion>().await?)
    }

    /// 清理 FakeIP 缓存
    pub async fn flush_fakeip(&self) -> Result<()> {
        let response = self
            .load_ctx()
            .build_request(Method::POST, "/cache/fakeip/flush")?
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("flush fakeip cache failed, {}", e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }

    /// 清理 DNS 缓存
    pub async fn flush_dns(&self) -> Result<()> {
        let response = self
            .load_ctx()
            .build_request(Method::POST, "/cache/dns/flush")?
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response
                .json::<ErrorResponse>()
                .await
                .map_or_else(|e| format!("flush dns cache failed, {}", e), |err_res| err_res.message);
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }

    /// 获取全部连接信息
    pub async fn get_connections(&self) -> Result<Connections> {
        let response = self
            .load_ctx()
            .build_request(Method::GET, "/connections")?
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("get all connections failed, {}", e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(response.json::<Connections>().await?)
    }

    /// 关闭全部连接
    pub async fn close_all_connections(&self) -> Result<()> {
        let response = self
            .load_ctx()
            .build_request(Method::DELETE, "/connections")?
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("close all connections failed, {}", e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }

    /// 关闭指定 ID 的连接
    pub async fn close_connection(&self, connection_id: &str) -> Result<()> {
        let response = self
            .load_ctx()
            .build_request(Method::DELETE, &format!("/connections/{connection_id}"))?
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response
                .json::<ErrorResponse>()
                .await
                .map_or_else(|e| format!("close connection failed, {}", e), |err_res| err_res.message);
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }

    /// 获取所有的代理组
    pub async fn get_groups(&self) -> Result<Groups> {
        let response = self.load_ctx().build_request(Method::GET, "/group")?.send().await?;
        if !response.status().is_success() {
            let err_msg = response
                .json::<ErrorResponse>()
                .await
                .map_or_else(|e| format!("get all groups failed, {}", e), |err_res| err_res.message);
            ret_failed_resp!("{}", err_msg);
        }
        Ok(response.json::<Groups>().await?)
    }

    /// 获取指定名称的代理组
    pub async fn get_group_by_name(&self, group_name: &str) -> Result<Proxy> {
        let group_name_encode = utf8_percent_encode(group_name, NON_ALPHANUMERIC);
        let response = self
            .load_ctx()
            .build_request(Method::GET, &format!("/group/{group_name_encode}"))?
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("get group[{}] failed, {}", group_name, e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(response.json::<Proxy>().await?)
    }

    /// 对指定代理组进行延迟测试, 同时清理代理组已固定的节点
    pub async fn delay_group(&self, group_name: &str, test_url: &str, timeout: u32) -> Result<HashMap<String, u32>> {
        let group_name_encode = utf8_percent_encode(group_name, NON_ALPHANUMERIC);
        let suffix_url = format!("/group/{group_name_encode}/delay");
        let req_timeout = Duration::from_millis(timeout as u64) + DEFAULT_REQUEST_TIMEOUT;
        let response = self
            .load_ctx()
            .build_request(Method::GET, &suffix_url)?
            .query(&[("url", test_url), ("timeout", &timeout.to_string())])
            .timeout(req_timeout)
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("delay group[{}] failed, {}", group_name, e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(response.json::<HashMap<String, u32>>().await?)
    }

    /// 获取代理提供者信息
    pub async fn get_proxy_providers(&self) -> Result<ProxyProviders> {
        let response = self
            .load_ctx()
            .build_request(Method::GET, "/providers/proxies")?
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("get all proxy providers failed, {}", e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(response.json::<ProxyProviders>().await?)
    }

    /// 获取指定代理提供者信息
    pub async fn get_proxy_provider_by_name(&self, provider_name: &str) -> Result<ProxyProvider> {
        let provider_name_encode = utf8_percent_encode(provider_name, NON_ALPHANUMERIC);
        let response = self
            .load_ctx()
            .build_request(Method::GET, &format!("/providers/proxies/{provider_name_encode}"))?
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("get proxy provider[{}] failed, {}", provider_name, e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(response.json::<ProxyProvider>().await?)
    }

    /// 更新指定代理提供者信息
    pub async fn update_proxy_provider(&self, provider_name: &str) -> Result<()> {
        let provider_name_encode = utf8_percent_encode(provider_name, NON_ALPHANUMERIC);
        let response = self
            .load_ctx()
            .build_request(Method::PUT, &format!("/providers/proxies/{provider_name_encode}"))?
            .timeout(PROVIDER_UPDATE_TIMEOUT)
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("update proxy provider[{}] failed, {}", provider_name, e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }

    /// 对指定代理提供者进行健康检查
    pub async fn healthcheck_proxy_provider(&self, provider_name: &str) -> Result<()> {
        let provider_name_encode = utf8_percent_encode(provider_name, NON_ALPHANUMERIC);
        let suffix_url = format!("/providers/proxies/{provider_name_encode}/healthcheck");
        let response = self
            .load_ctx()
            .build_request(Method::GET, &suffix_url)?
            .timeout(Duration::from_secs(60))
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("healthcheck proxy provider[{}] failed, {}", provider_name, e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }

    /// 对指定代理提供者下的指定节点（非代理组）进行健康检查, 并返回新的延迟信息
    pub async fn healthcheck_node_in_provider(
        &self,
        provider_name: &str,
        proxy_name: &str,
        test_url: &str,
        timeout: u32,
    ) -> Result<ProxyDelay> {
        let provider_name_encode = utf8_percent_encode(provider_name, NON_ALPHANUMERIC);
        let proxy_name_encode = utf8_percent_encode(proxy_name, NON_ALPHANUMERIC);
        let suffix_url = format!("/providers/proxies/{provider_name_encode}/{proxy_name_encode}/healthcheck");
        let req_timeout = Duration::from_millis(timeout as u64) + DEFAULT_REQUEST_TIMEOUT;
        let response = self
            .load_ctx()
            .build_request(Method::GET, &suffix_url)?
            .query(&[("url", test_url), ("timeout", &timeout.to_string())])
            .timeout(req_timeout)
            .send()
            .await?;
        if !response.status().is_success() {
            // maybe proxy delay is timeout response, try parse it.
            match response.json::<ErrorResponse>().await {
                Ok(err_res) => {
                    log::debug!("healthcheck node[{}] error: {}", proxy_name, err_res.message);
                    return Ok(ProxyDelay { delay: 0 });
                }
                Err(e) => {
                    ret_failed_resp!("healthcheck node[{}] failed, {}", proxy_name, e);
                }
            }
        }
        Ok(response.json::<ProxyDelay>().await?)
    }

    /// 获取所有代理信息
    pub async fn get_proxies(&self) -> Result<Proxies> {
        let response = self.load_ctx().build_request(Method::GET, "/proxies")?.send().await?;
        if !response.status().is_success() {
            let err_msg = response
                .json::<ErrorResponse>()
                .await
                .map_or_else(|e| format!("get all proxies failed, {}", e), |err_res| err_res.message);
            ret_failed_resp!("{}", err_msg);
        }
        Ok(response.json::<Proxies>().await?)
    }

    /// 获取指定代理信息
    pub async fn get_proxy_by_name(&self, proxy_name: &str) -> Result<Proxy> {
        let proxy_name_encode = utf8_percent_encode(proxy_name, NON_ALPHANUMERIC);
        let response = self
            .load_ctx()
            .build_request(Method::GET, &format!("/proxies/{proxy_name_encode}"))?
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("get proxy[{}] failed, {}", proxy_name, e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(response.json::<Proxy>().await?)
    }

    /// 为指定代理选择节点
    ///
    /// 一般为指定代理组下使用指定的代理节点 【代理组/节点】
    pub async fn select_node_for_group(&self, group_name: &str, node: &str) -> Result<()> {
        let group_name_encode = utf8_percent_encode(group_name, NON_ALPHANUMERIC);
        let body = json!({ "name": node });
        let response = self
            .load_ctx()
            .build_request(Method::PUT, &format!("/proxies/{group_name_encode}"))?
            .json(&body)
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("select node[{}] for group[{}] failed, {}", node, group_name, e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }

    /// 指定代理组下不再使用固定的代理节点
    ///
    /// 一般用于自动选择的代理组（例如：URLTest 类型的代理组）下的节点
    pub async fn unfixed_proxy(&self, group_name: &str) -> Result<()> {
        let group_name_encode = utf8_percent_encode(group_name, NON_ALPHANUMERIC);
        let response = self
            .load_ctx()
            .build_request(Method::DELETE, &format!("/proxies/{group_name_encode}"))?
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("unfixed group[{}] failed, {}", group_name, e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }

    /// 对指定代理进行延迟测试
    ///
    /// 一般用于代理节点的延迟测试，也可传代理组名称（只会测试代理组下选中的代理节点）
    pub async fn delay_proxy_by_name(&self, proxy_name: &str, test_url: &str, timeout: u32) -> Result<ProxyDelay> {
        let proxy_name_encode = utf8_percent_encode(proxy_name, NON_ALPHANUMERIC);
        let suffix_url = format!("/proxies/{proxy_name_encode}/delay");
        let req_timeout = Duration::from_millis(timeout as u64) + DEFAULT_REQUEST_TIMEOUT;
        let response = self
            .load_ctx()
            .build_request(Method::GET, &suffix_url)?
            .query(&[("timeout", &timeout.to_string()), ("url", &test_url.to_string())])
            .timeout(req_timeout)
            .send()
            .await?;
        if !response.status().is_success() {
            match response.json::<ErrorResponse>().await {
                Ok(err_res) => {
                    log::debug!(
                        "delay proxy[{}], mark it timeout, response error message: {}",
                        proxy_name,
                        err_res.message
                    );
                    return Ok(ProxyDelay { delay: 0 });
                }
                Err(e) => {
                    ret_failed_resp!("delay proxy[{}] failed, {}", proxy_name, e);
                }
            }
        }
        Ok(response.json::<ProxyDelay>().await?)
    }

    /// 获取所有规则信息
    pub async fn get_rules(&self) -> Result<Rules> {
        let response = self.load_ctx().build_request(Method::GET, "/rules")?.send().await?;
        if !response.status().is_success() {
            let err_msg = response
                .json::<ErrorResponse>()
                .await
                .map_or_else(|e| format!("get all rules failed, {}", e), |err_res| err_res.message);
            ret_failed_resp!("{}", err_msg);
        }
        Ok(response.json::<Rules>().await?)
    }

    /// 获取所有规则提供者信息
    pub async fn get_rule_providers(&self) -> Result<RuleProviders> {
        let response = self
            .load_ctx()
            .build_request(Method::GET, "/providers/rules")?
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("get all rule providers failed, {}", e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(response.json::<RuleProviders>().await?)
    }

    /// 更新规则提供者信息
    pub async fn update_rule_provider(&self, provider_name: &str) -> Result<()> {
        let provider_name_encode = utf8_percent_encode(provider_name, NON_ALPHANUMERIC);
        let response = self
            .load_ctx()
            .build_request(Method::PUT, &format!("/providers/rules/{provider_name_encode}"))?
            .timeout(PROVIDER_UPDATE_TIMEOUT)
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("update rule provider[{}] failed, {}", provider_name, e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }

    /// 获取基础配置
    pub async fn get_base_config(&self) -> Result<BaseConfig> {
        let response = self.load_ctx().build_request(Method::GET, "/configs")?.send().await?;
        if !response.status().is_success() {
            let err_msg = response
                .json::<ErrorResponse>()
                .await
                .map_or_else(|e| format!("get base config failed, {}", e), |err_res| err_res.message);
            ret_failed_resp!("{}", err_msg);
        }
        Ok(response.json::<BaseConfig>().await?)
    }

    /// 重新加载配置
    pub async fn reload_config(&self, force: bool, config_path: &str) -> Result<()> {
        let response = self
            .load_ctx()
            .build_request(Method::PUT, "/configs")?
            .timeout(Duration::from_secs(60))
            .query(&[("force", force)])
            .json(&json!({ "path": config_path }))
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("reload base config failed, {}", e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }

    /// 更新基础配置
    pub async fn patch_base_config<D: serde::Serialize + Clone + Sync>(&self, data: &D) -> Result<()> {
        let response = self
            .load_ctx()
            .build_request(Method::PATCH, "/configs")?
            .json(&data)
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("patch base config failed, {}", e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }

    /// 更新 Geo, 同 [`upgrade_geo`](crate::mihomo::Mihomo::upgrade_geo)
    pub async fn update_geo(&self) -> Result<()> {
        let response = self
            .load_ctx()
            .build_request(Method::POST, "/configs/geo")?
            .timeout(Duration::from_secs(60))
            .send()
            .await?;
        if !response.status().is_success() {
            let err_msg = response.json::<ErrorResponse>().await.map_or_else(
                |e| format!("update geo database failed, {}", e),
                |err_res| err_res.message,
            );
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }

    /// 重启核心
    pub async fn restart(&self) -> Result<()> {
        let response = self.load_ctx().build_request(Method::POST, "/restart")?.send().await?;
        if !response.status().is_success() {
            let err_msg = response
                .json::<ErrorResponse>()
                .await
                .map_or_else(|e| format!("restart core failed, {}", e), |err_res| err_res.message);
            ret_failed_resp!("{}", err_msg);
        }
        Ok(())
    }
}
