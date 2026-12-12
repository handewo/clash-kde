// SPDX-FileCopyrightText: 2025 oomeow
// SPDX-FileContributor: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! Taken from tauri-plugin-mihomo @ 7e4fa8642cf6c394ed88b5a969420d8eab60087f
//! (`src/stream.rs`), reduced to TCP and unix sockets: there is no Windows here.

use std::pin::Pin;
use std::task::{Context, Poll};

use futures_util::{
    SinkExt, Stream, StreamExt,
    stream::{SplitSink, SplitStream},
};
use tokio::net::{TcpStream, UnixStream};
use tokio_tungstenite::{MaybeTlsStream, WebSocketStream, tungstenite::Message};

use crate::{Error, Result};

/// A websocket over TCP or over the core's unix socket.
pub enum WsStream {
    Tcp(WebSocketStream<MaybeTlsStream<TcpStream>>),
    Socket(WebSocketStream<UnixStream>),
}

impl From<WebSocketStream<MaybeTlsStream<TcpStream>>> for WsStream {
    fn from(value: WebSocketStream<MaybeTlsStream<TcpStream>>) -> Self {
        Self::Tcp(value)
    }
}

impl From<WebSocketStream<UnixStream>> for WsStream {
    fn from(value: WebSocketStream<UnixStream>) -> Self {
        Self::Socket(value)
    }
}

impl WsStream {
    pub fn split(self) -> (WsWriteKind, WsReadKind) {
        match self {
            Self::Tcp(stream) => {
                let (write, read) = stream.split();
                (WsWriteKind::Tcp(write), WsReadKind::Tcp(read))
            }
            Self::Socket(stream) => {
                let (write, read) = stream.split();
                (WsWriteKind::Socket(write), WsReadKind::Socket(read))
            }
        }
    }
}

pub enum WsReadKind {
    Tcp(SplitStream<WebSocketStream<MaybeTlsStream<TcpStream>>>),
    Socket(SplitStream<WebSocketStream<UnixStream>>),
}

impl Stream for WsReadKind {
    type Item = std::result::Result<Message, tokio_tungstenite::tungstenite::Error>;

    fn poll_next(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Option<Self::Item>> {
        match self.get_mut() {
            Self::Tcp(read) => read.poll_next_unpin(cx),
            Self::Socket(read) => read.poll_next_unpin(cx),
        }
    }
}

pub enum WsWriteKind {
    Tcp(SplitSink<WebSocketStream<MaybeTlsStream<TcpStream>>, Message>),
    Socket(SplitSink<WebSocketStream<UnixStream>, Message>),
}

impl WsWriteKind {
    pub async fn send(&mut self, message: Message) -> Result<()> {
        match self {
            Self::Tcp(write) => write.send(message).await?,
            Self::Socket(write) => write.send(message).await?,
        }
        Ok(())
    }
}

pub async fn connect_to_socket(socket_path: &str) -> Result<UnixStream> {
    if !std::path::Path::new(socket_path).exists() {
        return Err(Error::Io(std::io::Error::new(
            std::io::ErrorKind::NotFound,
            format!("socket path: {socket_path} not found"),
        )));
    }
    Ok(UnixStream::connect(socket_path).await?)
}
