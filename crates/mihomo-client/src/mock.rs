// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! An in-process unix-socket mock of the mihomo REST + WebSocket API.
//!
//! Used by `--mock-mihomo` and `--smoke` runs to exercise every UI page
//! (proxies, delay tests, node switching, profiles, connections, logs, rules,
//! settings, live traffic charts) without spawning `verge-mihomo` or requiring
//! network access.

use futures_util::{SinkExt, StreamExt};
use percent_encoding::percent_decode_str;
use serde_json::{Value, json};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::pin::Pin;
use std::sync::{Arc, Mutex};
use std::task::{Context, Poll};
use std::time::Duration;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt, ReadBuf};
use tokio::net::{UnixListener, UnixStream};
use tokio_tungstenite::WebSocketStream;
use tokio_tungstenite::tungstenite::Message;

use crate::{DEFAULT_REQUEST_TIMEOUT, Mihomo, MihomoContext, Protocol};

/// Handle to a running in-process mock mihomo server. Dropping it removes the
/// unix socket file.
pub struct MockServer {
    socket_path: PathBuf,
    task: tokio::task::JoinHandle<()>,
}

impl MockServer {
    /// Starts the mock server bound to `socket_path` on the current tokio runtime.
    pub fn start(socket_path: PathBuf) -> std::io::Result<Self> {
        if let Some(parent) = socket_path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let _ = std::fs::remove_file(&socket_path);
        let listener = UnixListener::bind(&socket_path)?;
        let state = Arc::new(Mutex::new(MockState::seeded()));
        let task = tokio::spawn(serve(listener, state));
        Ok(Self { socket_path, task })
    }

    /// Builds a [`Mihomo`] client connected to this mock server.
    pub fn client(&self) -> crate::Result<Mihomo> {
        let path = self.socket_path.to_string_lossy().into_owned();
        let http = MihomoContext::build_client(&Protocol::LocalSocket, Some(&path))?;
        Ok(Mihomo::new(MihomoContext::new(
            Protocol::LocalSocket,
            None,
            None,
            None,
            Some(path),
            DEFAULT_REQUEST_TIMEOUT,
            http,
        )))
    }

    pub fn socket_path(&self) -> &Path {
        &self.socket_path
    }
}

impl Drop for MockServer {
    fn drop(&mut self) {
        self.task.abort();
        let _ = std::fs::remove_file(&self.socket_path);
    }
}

/// The name of a node as subscriptions really give them, too long for a node card:
/// what shows that a long name is cut short and scrolls.
pub const LONG_NODE_NAME: &str = "Hong Kong 02 | IEPL Premium Line | Netflix, Disney+ and YouTube Unlock | x1.5 Rate";

/// The stack the TUN section starts with, as the core names it: mihomo's own.
pub const STARTING_TUN_STACK: &str = "Mips";

struct MockState {
    mode: String,
    allow_lan: bool,
    ipv6: bool,
    unified_delay: bool,
    log_level: String,
    find_process_mode: String,
    mixed_port: u16,
    socks_port: u16,
    http_port: u16,
    /// The TUN section as the core reports it, in the core's own keys.
    tun: Value,
    /// Group name -> currently selected member.
    selections: HashMap<String, String>,
    /// Node name -> latest measured delay (ms).
    delays: HashMap<String, u32>,
    connections: Vec<Value>,
    upload_total: u64,
    download_total: u64,
    tick: u64,
}

impl MockState {
    fn seeded() -> Self {
        let mut selections = HashMap::new();
        selections.insert("Proxy".into(), "Tokyo 01".into());
        selections.insert("Auto".into(), "Hong Kong 01".into());
        selections.insert("Streaming".into(), "Singapore 01".into());
        selections.insert("GLOBAL".into(), "Proxy".into());

        let mut delays = HashMap::new();
        delays.insert("Hong Kong 01".into(), 34);
        delays.insert("Tokyo 01".into(), 48);
        delays.insert("Tokyo 02".into(), 62);
        delays.insert("Singapore 01".into(), 85);
        delays.insert("San Jose 01".into(), 145);
        delays.insert("Frankfurt 01".into(), 182);
        delays.insert("London 01".into(), 218);
        delays.insert("Relay Slow".into(), 0);
        delays.insert(LONG_NODE_NAME.into(), 96);

        let connections = vec![
            json!({
                "id": "conn-1",
                "metadata": {
                    "network": "tcp",
                    "type": "HTTP",
                    "sourceIP": "127.0.0.1",
                    "destinationIP": "140.82.121.4",
                    "sourcePort": "52418",
                    "destinationPort": "443",
                    "host": "github.com",
                    "dnsMode": "normal",
                    "process": "firefox",
                    "processPath": "/usr/bin/firefox"
                },
                "upload": 184_320,
                "download": 2_458_624,
                "start": "2026-12-12T02:10:00Z",
                "chains": ["Tokyo 01", "Proxy"],
                "rule": "DomainSuffix",
                "rulePayload": "github.com"
            }),
            json!({
                "id": "conn-2",
                "metadata": {
                    "network": "tcp",
                    "type": "Socks5",
                    "sourceIP": "127.0.0.1",
                    "destinationIP": "142.250.196.78",
                    "sourcePort": "52490",
                    "destinationPort": "443",
                    "host": "www.youtube.com",
                    "dnsMode": "normal",
                    "process": "firefox",
                    "processPath": "/usr/bin/firefox"
                },
                "upload": 92_160,
                "download": 14_820_400,
                "start": "2026-12-12T02:11:15Z",
                "chains": ["Singapore 01", "Streaming"],
                "rule": "GeoSite",
                "rulePayload": "youtube"
            }),
            json!({
                "id": "conn-3",
                "metadata": {
                    "network": "udp",
                    "type": "Socks5",
                    "sourceIP": "127.0.0.1",
                    "destinationIP": "1.1.1.1",
                    "sourcePort": "41882",
                    "destinationPort": "443",
                    "host": "cloudflare.com",
                    "dnsMode": "normal",
                    "process": "curl",
                    "processPath": "/usr/bin/curl"
                },
                "upload": 4_096,
                "download": 18_432,
                "start": "2026-12-12T02:12:04Z",
                "chains": ["Hong Kong 01", "Auto"],
                "rule": "IPCIDR",
                "rulePayload": "1.1.1.0/24"
            }),
            json!({
                "id": "conn-4",
                "metadata": {
                    "network": "tcp",
                    "type": "HTTP",
                    "sourceIP": "127.0.0.1",
                    "destinationIP": "192.168.1.10",
                    "sourcePort": "54001",
                    "destinationPort": "8080",
                    "host": "nas.local",
                    "dnsMode": "normal",
                    "process": "dolphin",
                    "processPath": "/usr/bin/dolphin"
                },
                "upload": 512_000,
                "download": 1_048_576,
                "start": "2026-12-12T02:12:30Z",
                "chains": ["DIRECT"],
                "rule": "RuleSet",
                "rulePayload": "private"
            }),
        ];

        Self {
            mode: "rule".into(),
            allow_lan: false,
            ipv6: true,
            unified_delay: true,
            log_level: "info".into(),
            // The real core's default, which the app leaves in place.
            find_process_mode: "strict".into(),
            mixed_port: 7897,
            socks_port: 7898,
            http_port: 7899,
            tun: Self::starting_tun(),
            selections,
            delays,
            connections,
            upload_total: 792_576,
            download_total: 18_346_032,
            tick: 0,
        }
    }

    fn proxies_json(&self) -> Value {
        let make_node = |name: &str, kind: &str, udp: bool, tfo: bool| {
            let delay = self.delays.get(name).copied().unwrap_or(0);
            let history = if delay > 0 {
                json!([{ "time": "2026-12-12T02:10:00Z", "delay": delay }])
            } else {
                json!([])
            };
            json!({
                "name": name,
                "type": kind,
                "alive": delay > 0 || name == "DIRECT" || name == "REJECT",
                "udp": udp,
                "xudp": udp,
                "tfo": tfo,
                "mptcp": false,
                "smux": false,
                "history": history,
            })
        };

        let proxy_now = self
            .selections
            .get("Proxy")
            .cloned()
            .unwrap_or_else(|| "Tokyo 01".into());
        let auto_now = self
            .selections
            .get("Auto")
            .cloned()
            .unwrap_or_else(|| "Hong Kong 01".into());
        let stream_now = self
            .selections
            .get("Streaming")
            .cloned()
            .unwrap_or_else(|| "Singapore 01".into());
        let global_now = self.selections.get("GLOBAL").cloned().unwrap_or_else(|| "Proxy".into());

        json!({
            "proxies": {
                "DIRECT": make_node("DIRECT", "Direct", true, false),
                "REJECT": make_node("REJECT", "Reject", false, false),
                "Hong Kong 01": make_node("Hong Kong 01", "Hysteria2", true, true),
                "Tokyo 01": make_node("Tokyo 01", "Vless", true, true),
                "Tokyo 02": make_node("Tokyo 02", "Shadowsocks", true, false),
                "Singapore 01": make_node("Singapore 01", "Trojan", true, true),
                "San Jose 01": make_node("San Jose 01", "Vmess", true, false),
                "Frankfurt 01": make_node("Frankfurt 01", "Vless", true, true),
                "London 01": make_node("London 01", "Shadowsocks", false, false),
                "Relay Slow": make_node("Relay Slow", "Trojan", false, false),
                (LONG_NODE_NAME): make_node(LONG_NODE_NAME, "Vless", true, false),
                "Proxy": {
                    "name": "Proxy",
                    "type": "Selector",
                    "alive": true,
                    "udp": true,
                    "now": proxy_now,
                    "all": ["Auto", "Hong Kong 01", "Tokyo 01", "Tokyo 02", "Singapore 01", "San Jose 01", "Frankfurt 01", "London 01", "Relay Slow", LONG_NODE_NAME, "DIRECT"],
                    "history": []
                },
                "Auto": {
                    "name": "Auto",
                    "type": "URLTest",
                    "alive": true,
                    "udp": true,
                    "now": auto_now,
                    "testUrl": "https://www.gstatic.com/generate_204",
                    "all": ["Hong Kong 01", "Tokyo 01", "Tokyo 02", "Singapore 01"],
                    "history": []
                },
                "Streaming": {
                    "name": "Streaming",
                    "type": "Selector",
                    "alive": true,
                    "udp": true,
                    "now": stream_now,
                    "all": ["Singapore 01", "Tokyo 01", "San Jose 01", "London 01", "DIRECT"],
                    "history": []
                },
                "GLOBAL": {
                    "name": "GLOBAL",
                    "type": "Selector",
                    "alive": true,
                    "udp": true,
                    "now": global_now,
                    "all": ["Proxy", "Auto", "Streaming", "DIRECT", "REJECT"],
                    "history": []
                }
            }
        })
    }

    /// What the core answers of the TUN section for the configuration the
    /// application starts with: off, with mihomo's own stack and its routes.
    /// What is false or empty the core leaves out.
    fn starting_tun() -> Value {
        json!({
            "enable": false,
            "device": "",
            "stack": STARTING_TUN_STACK,
            "dns-hijack": ["any:53"],
            "auto-route": true,
            "auto-detect-interface": true,
            "file-descriptor": 0
        })
    }

    /// The TUN section of a configuration file as the core reports it once it
    /// has loaded the file: the section's settings, the stack under the name
    /// the core gives it. None where the file has no section.
    fn tun_of_file(text: &str) -> Option<Value> {
        let config = serde_yaml_ng::from_str::<serde_yaml_ng::Value>(text).ok()?;
        if !config.get("tun")?.is_mapping() {
            return None;
        }
        let mut tun = serde_json::to_value(config.get("tun")?).ok()?;
        // The core names its stacks its own way, whatever case the file has.
        let stack = tun.get("stack").and_then(Value::as_str).map(str::to_ascii_lowercase);
        if let Some(stack) = stack {
            let canonical = match stack.as_str() {
                "system" => "System",
                "gvisor" => "gVisor",
                "mixed" => "Mixed",
                "mips" => "Mips",
                _ => "",
            };
            if !canonical.is_empty() {
                tun["stack"] = Value::String(canonical.to_owned());
            }
        }
        Some(tun)
    }

    fn base_config_json(&self) -> Value {
        let mut config = json!({
            "port": self.http_port,
            "socks-port": self.socks_port,
            "redir-port": 0,
            "tproxy-port": 0,
            "mixed-port": self.mixed_port,
            "allow-lan": self.allow_lan,
            "bind-address": "*",
            "mode": self.mode,
            "unified-delay": self.unified_delay,
            "log-level": self.log_level,
            "ipv6": self.ipv6,
            "find-process-mode": self.find_process_mode
        });
        if let Some(object) = config.as_object_mut() {
            object.insert("tun".to_owned(), self.tun.clone());
        }
        config
    }

    fn rules_json() -> Value {
        json!({
            "rules": [
                { "type": "RuleSet", "payload": "reject", "proxy": "REJECT", "size": 48210 },
                { "type": "RuleSet", "payload": "private", "proxy": "DIRECT", "size": 124 },
                { "type": "Domain", "payload": "api.github.com", "proxy": "Proxy", "size": 1 },
                { "type": "DomainSuffix", "payload": "github.com", "proxy": "Proxy", "size": 1 },
                { "type": "DomainSuffix", "payload": "kde.org", "proxy": "DIRECT", "size": 1 },
                { "type": "DomainKeyword", "payload": "anthropic", "proxy": "Proxy", "size": 1 },
                { "type": "GeoSite", "payload": "youtube", "proxy": "Streaming", "size": 152 },
                { "type": "GeoSite", "payload": "netflix", "proxy": "Streaming", "size": 84 },
                { "type": "GeoSite", "payload": "cn", "proxy": "DIRECT", "size": 48120 },
                { "type": "ProcessName", "payload": "qbittorrent", "proxy": "DIRECT", "size": 1 },
                { "type": "IPCIDR", "payload": "1.1.1.0/24", "proxy": "Auto", "size": 1 },
                { "type": "IPCIDR", "payload": "192.168.0.0/16", "proxy": "DIRECT", "size": 1 },
                { "type": "GeoIP", "payload": "CN", "proxy": "DIRECT", "size": 8241 },
                { "type": "Match", "payload": "", "proxy": "Proxy", "size": 1 }
            ]
        })
    }

    fn rule_providers_json() -> Value {
        json!({
            "providers": {
                "reject": {
                    "name": "reject",
                    "type": "Rule",
                    "vehicleType": "HTTP",
                    "behavior": "Domain",
                    "format": "YamlRule",
                    "ruleCount": 48210,
                    "updatedAt": "2026-12-12T01:00:00Z"
                },
                "private": {
                    "name": "private",
                    "type": "Rule",
                    "vehicleType": "File",
                    "behavior": "Classical",
                    "format": "YamlRule",
                    "ruleCount": 124,
                    "updatedAt": "2026-12-12T01:00:00Z"
                }
            }
        })
    }

    fn connections_snapshot(&mut self) -> Value {
        self.tick = self.tick.wrapping_add(1);
        let up_delta = 12_800 + (self.tick % 7) * 4_200;
        let down_delta = 86_400 + (self.tick % 11) * 28_000;
        self.upload_total += up_delta;
        self.download_total += down_delta;
        if let Some(first) = self.connections.first_mut()
            && let Some(obj) = first.as_object_mut()
        {
            let up = obj.get("upload").and_then(Value::as_u64).unwrap_or(0) + up_delta;
            let down = obj.get("download").and_then(Value::as_u64).unwrap_or(0) + down_delta;
            obj.insert("upload".into(), json!(up));
            obj.insert("download".into(), json!(down));
        }
        json!({
            "downloadTotal": self.download_total,
            "uploadTotal": self.upload_total,
            "memory": 48_234_496u64 + (self.tick % 5) * 131_072,
            "connections": self.connections
        })
    }
}

async fn serve(listener: UnixListener, state: Arc<Mutex<MockState>>) {
    while let Ok((stream, _)) = listener.accept().await {
        tokio::spawn(handle_connection(stream, Arc::clone(&state)));
    }
}

struct HeadThenStream {
    head: std::io::Cursor<Vec<u8>>,
    inner: UnixStream,
}

impl AsyncRead for HeadThenStream {
    fn poll_read(mut self: Pin<&mut Self>, cx: &mut Context<'_>, buf: &mut ReadBuf<'_>) -> Poll<std::io::Result<()>> {
        let pos = self.head.position() as usize;
        let rest = &self.head.get_ref()[pos..];
        if !rest.is_empty() {
            let n = rest.len().min(buf.remaining());
            buf.put_slice(&rest[..n]);
            self.head.set_position((pos + n) as u64);
            return Poll::Ready(Ok(()));
        }
        Pin::new(&mut self.inner).poll_read(cx, buf)
    }
}

impl AsyncWrite for HeadThenStream {
    fn poll_write(mut self: Pin<&mut Self>, cx: &mut Context<'_>, buf: &[u8]) -> Poll<std::io::Result<usize>> {
        Pin::new(&mut self.inner).poll_write(cx, buf)
    }

    fn poll_flush(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<std::io::Result<()>> {
        Pin::new(&mut self.inner).poll_flush(cx)
    }

    fn poll_shutdown(mut self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<std::io::Result<()>> {
        Pin::new(&mut self.inner).poll_shutdown(cx)
    }
}

async fn handle_connection(mut stream: UnixStream, state: Arc<Mutex<MockState>>) {
    let mut head = Vec::with_capacity(1024);
    let mut byte = [0u8; 1];
    loop {
        match stream.read(&mut byte).await {
            Ok(0) | Err(_) => return,
            Ok(_) => {
                head.push(byte[0]);
                if head.ends_with(b"\r\n\r\n") || head.len() > 32 * 1024 {
                    break;
                }
            }
        }
    }

    let (method, target, is_ws, content_length) = {
        let head_text = String::from_utf8_lossy(&head);
        let mut lines = head_text.lines();
        let Some(request_line) = lines.next() else {
            return;
        };
        let mut parts = request_line.split_whitespace();
        let method = parts.next().unwrap_or("").to_owned();
        let target = parts.next().unwrap_or("/").to_owned();

        let mut is_ws = false;
        let mut content_length: usize = 0;
        for line in lines {
            let lower = line.to_ascii_lowercase();
            if lower.starts_with("upgrade:") && lower.contains("websocket") {
                is_ws = true;
            } else if let Some(rest) = lower.strip_prefix("content-length:") {
                content_length = rest.trim().parse().unwrap_or(0);
            }
        }
        (method, target, is_ws, content_length)
    };

    if is_ws {
        let wrapped = HeadThenStream {
            head: std::io::Cursor::new(head),
            inner: stream,
        };
        if let Ok(ws) = tokio_tungstenite::accept_async(wrapped).await {
            handle_ws(ws, &target, state).await;
        }
        return;
    }

    let mut body = vec![0u8; content_length];
    if content_length > 0 && stream.read_exact(&mut body).await.is_err() {
        return;
    }

    let path = target.split('?').next().unwrap_or(&target);
    let (status, payload) = handle_http(&method, path, &body, &state);
    let response = if let Some(json_body) = payload {
        format!(
            "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{json_body}",
            json_body.len()
        )
    } else {
        format!("HTTP/1.1 {status}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
    };
    let _ = stream.write_all(response.as_bytes()).await;
}

fn handle_http(method: &str, path: &str, body: &[u8], state: &Arc<Mutex<MockState>>) -> (&'static str, Option<String>) {
    let mut st = state.lock().unwrap_or_else(|e| e.into_inner());
    match (method, path) {
        ("GET", "/version") => ("200 OK", Some(r#"{"meta":true,"version":"v1.19.34-mock"}"#.to_owned())),
        ("GET", "/configs") => ("200 OK", Some(st.base_config_json().to_string())),
        ("PATCH", "/configs") => {
            if let Ok(patch) = serde_json::from_slice::<Value>(body) {
                if let Some(m) = patch.get("mode").and_then(Value::as_str) {
                    st.mode = m.to_lowercase();
                }
                if let Some(v) = patch.get("allow-lan").and_then(Value::as_bool) {
                    st.allow_lan = v;
                }
                if let Some(v) = patch.get("ipv6").and_then(Value::as_bool) {
                    st.ipv6 = v;
                }
                if let Some(v) = patch.get("unified-delay").and_then(Value::as_bool) {
                    st.unified_delay = v;
                }
                if let Some(v) = patch.get("log-level").and_then(Value::as_str) {
                    st.log_level = v.to_owned();
                }
                if let Some(v) = patch.get("find-process-mode").and_then(Value::as_str) {
                    st.find_process_mode = v.to_owned();
                }
                if let Some(v) = patch.get("mixed-port").and_then(Value::as_u64) {
                    st.mixed_port = v as u16;
                }
                if let Some(v) = patch.get("socks-port").and_then(Value::as_u64) {
                    st.socks_port = v as u16;
                }
                if let Some(v) = patch.get("port").and_then(Value::as_u64) {
                    st.http_port = v as u16;
                }
                // The core takes the settings it is given over the ones it has.
                if let Some(tun) = patch.get("tun").and_then(Value::as_object)
                    && let Some(current) = st.tun.as_object_mut()
                {
                    current.extend(tun.iter().map(|(key, value)| (key.clone(), value.clone())));
                }
            }
            ("204 No Content", None)
        }
        ("PUT", "/configs") => {
            // The core loads the whole configuration from the file at `path`. Of
            // it, the mock takes the process lookup mode and the TUN settings,
            // so that reloading the configuration changes them as it does in
            // the real core.
            if let Ok(body) = serde_json::from_slice::<Value>(body)
                && let Some(path) = body.get("path").and_then(Value::as_str)
                && let Ok(text) = std::fs::read_to_string(path)
            {
                if let Some(mode) = text
                    .lines()
                    .find_map(|line| line.trim().strip_prefix("find-process-mode:"))
                {
                    st.find_process_mode = mode.trim().trim_matches(['"', '\'']).to_owned();
                }
                if let Some(tun) = MockState::tun_of_file(&text) {
                    st.tun = tun;
                }
            }
            ("204 No Content", None)
        }
        ("GET", "/proxies") => ("200 OK", Some(st.proxies_json().to_string())),
        ("GET", "/providers/proxies") => (
            "200 OK",
            Some(
                json!({
                    "providers": {
                        "Airport Main": {
                            "name": "Airport Main",
                            "type": "Proxy",
                            "vehicleType": "HTTP",
                            "updatedAt": "2026-12-12T01:30:00Z",
                            "subscriptionInfo": {
                                "Upload": 1_073_741_824u64,
                                "Download": 21_474_836_480u64,
                                "Total": 107_374_182_400u64,
                                "Expire": 1_893_456_000u64
                            },
                            "proxies": [
                                { "name": "Tokyo 01", "type": "Vless", "alive": true, "udp": true, "history": [{ "time": "2026-12-12T02:10:00Z", "delay": 48 }] },
                                { "name": "Singapore 01", "type": "Trojan", "alive": true, "udp": true, "history": [{ "time": "2026-12-12T02:10:00Z", "delay": 85 }] }
                            ]
                        }
                    }
                })
                .to_string(),
            ),
        ),
        ("GET", "/rules") => ("200 OK", Some(MockState::rules_json().to_string())),
        ("GET", "/providers/rules") => ("200 OK", Some(MockState::rule_providers_json().to_string())),
        ("GET", "/connections") => ("200 OK", Some(st.connections_snapshot().to_string())),
        ("DELETE", "/connections") => {
            st.connections.clear();
            ("204 No Content", None)
        }
        ("POST", "/configs/geo") => ("204 No Content", None),
        _ => {
            if let Some(rest) = path.strip_prefix("/proxies/") {
                if let Some(encoded_name) = rest.strip_suffix("/delay") {
                    let name = percent_decode_str(encoded_name).decode_utf8_lossy().into_owned();
                    let delay = st.delays.get(&name).copied().unwrap_or(55);
                    if delay == 0 {
                        return ("504 Gateway Timeout", Some(r#"{"message":"timeout"}"#.to_owned()));
                    }
                    return ("200 OK", Some(json!({ "delay": delay }).to_string()));
                }
                if method == "PUT" {
                    let group = percent_decode_str(rest).decode_utf8_lossy().into_owned();
                    if let Ok(req) = serde_json::from_slice::<Value>(body)
                        && let Some(node) = req.get("name").and_then(Value::as_str)
                    {
                        st.selections.insert(group, node.to_owned());
                    }
                    return ("204 No Content", None);
                }
            }
            if method == "DELETE"
                && let Some(id) = path.strip_prefix("/connections/")
            {
                st.connections
                    .retain(|c| c.get("id").and_then(Value::as_str) != Some(id));
                return ("204 No Content", None);
            }
            if method == "PUT" && (path.starts_with("/providers/rules/") || path.starts_with("/providers/proxies/")) {
                return ("204 No Content", None);
            }
            ("404 Not Found", Some(r#"{"message":"not found"}"#.to_owned()))
        }
    }
}

async fn handle_ws(mut ws: WebSocketStream<HeadThenStream>, target: &str, state: Arc<Mutex<MockState>>) {
    let path = target.split('?').next().unwrap_or(target);
    let mut seq: u64 = 0;
    let sample_logs = [
        (
            "info",
            "[TCP] 127.0.0.1:52418 --> github.com:443 match DomainSuffix(github.com) using Proxy[Tokyo 01]",
        ),
        (
            "info",
            "[TCP] 127.0.0.1:52490 --> www.youtube.com:443 match GeoSite(youtube) using Streaming[Singapore 01]",
        ),
        ("debug", "[DNS] github.com --> [140.82.121.4]"),
        ("warning", "[TCP] Relay Slow healthcheck timed out after 5000ms"),
        (
            "info",
            "[UDP] 127.0.0.1:41882 --> 1.1.1.1:443 match IPCIDR(1.1.1.0/24) using Auto[Hong Kong 01]",
        ),
        ("error", "[TCP] dial failed for Relay Slow: connection reset by peer"),
    ];

    loop {
        let frame = match path {
            "/traffic" => {
                let up = 18_400 + (seq % 7) * 6_400;
                let down = 142_000 + (seq % 11) * 44_000;
                json!({ "up": up, "down": down }).to_string()
            }
            "/memory" => {
                let inuse = 48_234_496u64 + (seq % 5) * 131_072;
                json!({ "inuse": inuse, "oslimit": 0 }).to_string()
            }
            "/connections" => {
                let mut st = state.lock().unwrap_or_else(|e| e.into_inner());
                st.connections_snapshot().to_string()
            }
            "/logs" => {
                let (kind, payload) = sample_logs[(seq as usize) % sample_logs.len()];
                json!({ "type": kind, "payload": payload }).to_string()
            }
            _ => return,
        };
        seq = seq.wrapping_add(1);

        if ws.send(Message::Text(frame.into())).await.is_err() {
            return;
        }
        tokio::select! {
            msg = ws.next() => {
                if matches!(msg, None | Some(Err(_)) | Some(Ok(Message::Close(_)))) {
                    return;
                }
            }
            () = tokio::time::sleep(Duration::from_millis(500)) => {}
        }
    }
}

#[cfg(test)]
#[allow(clippy::expect_used)]
mod tests {
    use super::MockState;
    use serde_json::json;

    #[test]
    fn the_tun_section_of_a_configuration_file_is_read_as_the_core_reports_it() {
        // What the application writes once its TUN settings were saved, with the stack as it names it.
        let text = concat!(
            "mixed-port: 7897\ntun:\n  enable: true\n  stack: mips\n  device: Mihomo\n  auto-route: true\n  strict-route: false\n",
            "  auto-detect-interface: true\n  dns-hijack:\n  - any:53\n  mtu: 1500\n  dns-mode: ''\n",
            "  route-exclude-address:\n  - 192.168.0.0/16\n  - fd00::/8\n  auto-redirect: false\n"
        );
        assert_eq!(
            MockState::tun_of_file(text),
            Some(json!({
                "enable": true,
                "stack": "Mips",
                "device": "Mihomo",
                "auto-route": true,
                "strict-route": false,
                "auto-detect-interface": true,
                "dns-hijack": ["any:53"],
                "mtu": 1500,
                "dns-mode": "",
                "route-exclude-address": ["192.168.0.0/16", "fd00::/8"],
                "auto-redirect": false
            }))
        );
        assert_eq!(
            MockState::tun_of_file("tun:\n  stack: gvisor\n"),
            Some(json!({ "stack": "gVisor" }))
        );
        assert_eq!(
            MockState::tun_of_file("tun:\n  stack: system\n"),
            Some(json!({ "stack": "System" }))
        );
        assert_eq!(
            MockState::tun_of_file("tun:\n  stack: Mixed\n"),
            Some(json!({ "stack": "Mixed" }))
        );
        // One the core does not know is left as written, for the application to say so.
        assert_eq!(
            MockState::tun_of_file("tun:\n  stack: lwip\n"),
            Some(json!({ "stack": "lwip" }))
        );
    }

    #[test]
    fn a_file_without_a_tun_section_leaves_the_mock_s_as_they_are() {
        assert_eq!(MockState::tun_of_file("mixed-port: 7897\n"), None);
        assert_eq!(MockState::tun_of_file("tun: null\n"), None);
        assert_eq!(MockState::tun_of_file("tun: off\n"), None);
        assert_eq!(MockState::tun_of_file("not: [valid"), None);
    }
}
