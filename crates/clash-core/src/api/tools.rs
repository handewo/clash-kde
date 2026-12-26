// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! M4 parity tools: IP geolocation lookup, Clash Verge Rev data migration,
//! proxy share-link parser (`ss://`, `vmess://`, `vless://`, `trojan://`,
//! `hysteria2://`), QR SVG generation, and deep-link import.

use super::{CmdResult, CommandFailure, StringifyErr as _};
use crate::config::{Config, IProfiles, IVerge, MixedPort};
use crate::core::handle::Handle;
use crate::utils::{dirs, help, qr, scheme};
use base64::Engine as _;
use percent_encoding::percent_decode_str;
use serde::{Deserialize, Serialize};
use serde_yaml_ng::{Mapping, Value};
use std::path::{Path, PathBuf};
use std::time::Duration;
use url::Url;

const CVR_DATA_DIR_NAME: &str = "io.github.clash-verge-rev.clash-verge-rev";

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IpInfo {
    pub ip: String,
    pub country: String,
    pub country_code: String,
    pub region: String,
    pub city: String,
    pub isp: String,
    pub asn: String,
    pub source: String,
}

/// Queries the current egress IP and geolocation through the active proxy
/// (falling back to a direct request when the core is stopped).
pub async fn get_ip_info() -> CmdResult<IpInfo> {
    let running = !matches!(
        *crate::core::CoreManager::global().get_running_mode(),
        crate::core::manager::RunningMode::NotRunning
    );
    let mut builder = reqwest::Client::builder()
        .timeout(Duration::from_secs(8))
        .user_agent("clash-kde");
    if running {
        let port = MixedPort::effective().await;
        if let Ok(proxy) = reqwest::Proxy::all(format!("http://127.0.0.1:{port}")) {
            builder = builder.proxy(proxy);
        }
    }
    let client = builder.build().stringify_err()?;

    // Try ip.sb first (works cleanly over IPv4/IPv6 with no API key), then ipapi.co.
    if let Ok(resp) = client.get("https://api.ip.sb/geoip").send().await
        && resp.status().is_success()
        && let Ok(val) = resp.json::<serde_json::Value>().await
        && let Some(ip) = val.get("ip").and_then(serde_json::Value::as_str)
    {
        return Ok(IpInfo {
            ip: ip.to_owned(),
            country: str_field(&val, "country"),
            country_code: str_field(&val, "country_code"),
            region: str_field(&val, "region"),
            city: str_field(&val, "city"),
            isp: str_field(&val, "isp"),
            asn: val
                .get("asn")
                .and_then(serde_json::Value::as_u64)
                .map_or_else(String::new, |n| format!("AS{n}")),
            source: "api.ip.sb".to_owned(),
        });
    }

    let resp = client.get("https://ipapi.co/json/").send().await.stringify_err()?;
    let val: serde_json::Value = resp.json().await.stringify_err()?;
    let ip = str_field(&val, "ip");
    if ip.is_empty() {
        return Err(CommandFailure::plain("IP lookup returned no address"));
    }
    Ok(IpInfo {
        ip,
        country: str_field(&val, "country_name"),
        country_code: str_field(&val, "country_code"),
        region: str_field(&val, "region"),
        city: str_field(&val, "city"),
        isp: str_field(&val, "org"),
        asn: str_field(&val, "asn"),
        source: "ipapi.co".to_owned(),
    })
}

fn str_field(val: &serde_json::Value, key: &str) -> String {
    val.get(key)
        .and_then(serde_json::Value::as_str)
        .unwrap_or_default()
        .to_owned()
}

/// Renders `content` into a standalone inline QR `<svg>` string.
pub fn encode_qr_svg(content: String) -> CmdResult<String> {
    qr::encode_svg(&content).stringify_err()
}

/// Imports a `clash://` or `clash-verge://` subscription deep link.
pub async fn import_deep_link(url: String) -> CmdResult<()> {
    scheme::resolve_scheme(&url).await.stringify_err()
}

// ---------------------------------------------------------------------------
// Import from Clash Verge Rev
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CvrDataSummary {
    pub found: bool,
    pub path: String,
    pub profile_count: usize,
    pub has_profiles_yaml: bool,
    pub has_clash_config: bool,
    pub has_verge_config: bool,
}

fn default_cvr_data_dir() -> Option<PathBuf> {
    ::dirs::data_dir().map(|root| root.join(CVR_DATA_DIR_NAME))
}

/// Inspects Clash Verge Rev's XDG data directory (or a caller-supplied path)
/// to preview what can be migrated into `clash-kde`.
pub fn detect_clash_verge_rev_data(source_dir: Option<String>) -> CmdResult<CvrDataSummary> {
    let dir = match source_dir.filter(|s| !s.trim().is_empty()) {
        Some(custom) => PathBuf::from(custom),
        None => default_cvr_data_dir().unwrap_or_else(|| PathBuf::from(CVR_DATA_DIR_NAME)),
    };
    let has_profiles_yaml = dir.join(dirs::PROFILE_YAML).is_file();
    let has_clash_config = dir.join(dirs::CLASH_CONFIG).is_file();
    let has_verge_config = dir.join(dirs::VERGE_CONFIG).is_file();
    let profiles_dir = dir.join("profiles");
    let profile_count = std::fs::read_dir(&profiles_dir).map_or(0, |entries| {
        entries.filter_map(Result::ok).filter(|e| e.path().is_file()).count()
    });
    let found = dir.is_dir() && (has_profiles_yaml || has_clash_config || has_verge_config || profile_count > 0);
    Ok(CvrDataSummary {
        found,
        path: dir.to_string_lossy().into_owned(),
        profile_count,
        has_profiles_yaml,
        has_clash_config,
        has_verge_config,
    })
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CvrImportReport {
    pub copied_files: usize,
    pub source_dir: String,
}

/**
 * The configuration files in Clash Verge Rev's directory that this application
 * cannot read as it reads its own. Each is read the way the application reads
 * it when it starts; one it cannot make sense of would leave it without its
 * profiles or its settings then, so nothing is imported while there is one.
 */
async fn unreadable_cvr_files(dir: &Path) -> Vec<String> {
    let mut problems = Vec::new();
    let path = dir.join(dirs::PROFILE_YAML);
    if path.is_file()
        && let Err(error) = help::read_yaml::<IProfiles>(&path).await
    {
        problems.push(format!(
            "the profile list of Clash Verge Rev ({}) cannot be read: {error:#}",
            dirs::PROFILE_YAML
        ));
    }
    let path = dir.join(dirs::VERGE_CONFIG);
    if path.is_file()
        && let Err(error) = help::read_yaml::<IVerge>(&path).await
    {
        problems.push(format!(
            "the settings of Clash Verge Rev ({}) cannot be read: {error:#}",
            dirs::VERGE_CONFIG
        ));
    }
    let path = dir.join(dirs::CLASH_CONFIG);
    if path.is_file()
        && let Err(error) = help::read_mapping(&path).await
    {
        problems.push(format!(
            "the core configuration of Clash Verge Rev ({}) cannot be read: {error:#}",
            dirs::CLASH_CONFIG
        ));
    }
    problems
}

/**
 * Brings a Clash Verge Rev installation into `clash-kde`: copies `profiles/`,
 * `profiles.yaml`, `config.yaml` and `verge.yaml` from its data directory into
 * `clash-kde`'s, formats kept, and makes what they hold the application's
 * configuration from then on. The application keeps its configuration in
 * memory and writes it back to the files when it ends, so the files are read
 * into it here: what it shows and what it saves are the imported profiles and
 * settings. All else the files decide — the running core's configuration, TUN
 * mode, the system proxy — is set up when the application starts.
 */
pub async fn import_from_clash_verge_rev(source_dir: Option<String>) -> CmdResult<CvrImportReport> {
    let src = match source_dir.filter(|s| !s.trim().is_empty()) {
        Some(custom) => PathBuf::from(custom),
        None => default_cvr_data_dir().ok_or_else(|| CommandFailure::plain("cannot locate XDG data directory"))?,
    };
    if !src.is_dir() {
        return Err(CommandFailure::plain(format!(
            "Clash Verge Rev data directory not found at {}",
            src.display()
        )));
    }
    let dst = dirs::app_home_dir().stringify_err()?;
    if src == dst {
        return Err(CommandFailure::plain(
            "source and destination directories are identical",
        ));
    }

    // Nothing is replaced before it is certain that every file can be read.
    let unreadable = unreadable_cvr_files(&src).await;
    if !unreadable.is_empty() {
        return Err(CommandFailure::plain(unreadable.join("; ")));
    }

    let copied_files = copy_cvr_files(&src, &dst).stringify_err()?;

    // What was imported becomes the application's configuration.
    Config::reload_from_files().await.stringify_err()?;
    Handle::refresh_verge();
    Handle::refresh_clash();
    crate::ports::events().emit("verge://refresh-profiles", serde_json::Value::Null);

    Ok(CvrImportReport {
        copied_files,
        source_dir: src.to_string_lossy().into_owned(),
    })
}

fn copy_cvr_files(src: &Path, dst: &Path) -> anyhow::Result<usize> {
    std::fs::create_dir_all(dst)?;
    let mut copied = 0usize;

    for filename in [dirs::PROFILE_YAML, dirs::CLASH_CONFIG, dirs::VERGE_CONFIG] {
        let from = src.join(filename);
        if from.is_file() {
            std::fs::copy(&from, dst.join(filename))?;
            copied += 1;
        }
    }

    let src_profiles = src.join("profiles");
    if src_profiles.is_dir() {
        let dst_profiles = dst.join("profiles");
        std::fs::create_dir_all(&dst_profiles)?;
        for entry in std::fs::read_dir(&src_profiles)? {
            let entry = entry?;
            let path = entry.path();
            if path.is_file() {
                std::fs::copy(&path, dst_profiles.join(entry.file_name()))?;
                copied += 1;
            }
        }
    }
    Ok(copied)
}

// ---------------------------------------------------------------------------
// Share-link URI parser -> Mihomo YAML profile
// ---------------------------------------------------------------------------

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ParsedShareLinks {
    pub count: usize,
    pub skipped: usize,
    pub yaml: String,
}

/// Parses one or more newline-separated proxy share links (`ss://`, `vmess://`,
/// `vless://`, `trojan://`, `hysteria2://`, `hy2://`) into a valid Mihomo YAML
/// configuration ready for `create_profile`.
pub fn parse_share_links(text: String) -> CmdResult<ParsedShareLinks> {
    let mut proxies: Vec<Value> = Vec::new();
    let mut names: Vec<Value> = Vec::new();
    let mut skipped = 0usize;

    for raw_line in text.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let parsed = if line.starts_with("ss://") {
            parse_ss(line)
        } else if line.starts_with("vmess://") {
            parse_vmess(line)
        } else if line.starts_with("vless://") {
            parse_vless(line)
        } else if line.starts_with("trojan://") {
            parse_trojan(line)
        } else if line.starts_with("hysteria2://") || line.starts_with("hy2://") {
            parse_hysteria2(line)
        } else {
            None
        };

        if let Some(mut map) = parsed {
            let base_name = map
                .get(Value::from("name"))
                .and_then(Value::as_str)
                .filter(|s| !s.is_empty())
                .map_or_else(|| format!("Node {}", proxies.len() + 1), ToOwned::to_owned);
            let unique_name = deduplicate_name(&base_name, &names);
            map.insert(Value::from("name"), Value::from(unique_name.clone()));
            names.push(Value::from(unique_name));
            proxies.push(Value::Mapping(map));
        } else {
            skipped += 1;
        }
    }

    if proxies.is_empty() {
        return Err(CommandFailure::plain(
            "no valid ss://, vmess://, vless://, trojan://, or hysteria2:// links found",
        ));
    }

    let mut proxy_group = Mapping::new();
    proxy_group.insert(Value::from("name"), Value::from("Proxy"));
    proxy_group.insert(Value::from("type"), Value::from("select"));
    let mut group_proxies = names;
    group_proxies.push(Value::from("DIRECT"));
    proxy_group.insert(Value::from("proxies"), Value::Sequence(group_proxies));

    let mut root = Mapping::new();
    root.insert(Value::from("proxies"), Value::Sequence(proxies.clone()));
    root.insert(
        Value::from("proxy-groups"),
        Value::Sequence(vec![Value::Mapping(proxy_group)]),
    );
    root.insert(Value::from("rules"), Value::Sequence(vec![Value::from("MATCH,Proxy")]));

    let yaml = serde_yaml_ng::to_string(&root).stringify_err()?;
    Ok(ParsedShareLinks {
        count: proxies.len(),
        skipped,
        yaml,
    })
}

fn deduplicate_name(base: &str, existing: &[Value]) -> String {
    let mut candidate = base.to_owned();
    let mut suffix = 2usize;
    while existing.iter().any(|v| v.as_str() == Some(candidate.as_str())) {
        candidate = format!("{base} ({suffix})");
        suffix += 1;
    }
    candidate
}

fn decode_b64_flexible(raw: &str) -> Option<Vec<u8>> {
    let cleaned = raw.trim().replace('-', "+").replace('_', "/");
    let padded = match cleaned.len() % 4 {
        2 => format!("{cleaned}=="),
        3 => format!("{cleaned}="),
        _ => cleaned,
    };
    base64::engine::general_purpose::STANDARD.decode(padded).ok()
}

fn decode_fragment(url: &Url) -> Option<String> {
    url.fragment()
        .map(|f| percent_decode_str(f).decode_utf8_lossy().into_owned())
        .filter(|s| !s.trim().is_empty())
}

fn parse_ss(uri: &str) -> Option<Mapping> {
    let url = Url::parse(uri).ok()?;
    let (cipher, password, server, port) = if let Some(port) = url.port()
        && let Some(host) = url.host_str()
    {
        let user = percent_decode_str(url.username()).decode_utf8_lossy().into_owned();
        if let Some(pass) = url.password() {
            let pass = percent_decode_str(pass).decode_utf8_lossy().into_owned();
            (user, pass, host.to_owned(), port)
        } else {
            let decoded = String::from_utf8(decode_b64_flexible(&user)?).ok()?;
            let (c, p) = decoded.split_once(':')?;
            (c.to_owned(), p.to_owned(), host.to_owned(), port)
        }
    } else {
        // Legacy SIP002 full-base64 form: ss://BASE64(method:pass@host:port)#name
        let body = uri.strip_prefix("ss://")?;
        let (encoded, _) = body.split_once('#').unwrap_or((body, ""));
        let decoded = String::from_utf8(decode_b64_flexible(encoded)?).ok()?;
        let (creds, hostport) = decoded.rsplit_once('@')?;
        let (c, p) = creds.split_once(':')?;
        let (h, port_str) = hostport.rsplit_once(':')?;
        let port: u16 = port_str.parse().ok()?;
        (c.to_owned(), p.to_owned(), h.to_owned(), port)
    };

    let mut m = Mapping::new();
    m.insert(
        Value::from("name"),
        Value::from(decode_fragment(&url).unwrap_or_else(|| server.clone())),
    );
    m.insert(Value::from("type"), Value::from("ss"));
    m.insert(Value::from("server"), Value::from(server));
    m.insert(Value::from("port"), Value::from(port));
    m.insert(Value::from("cipher"), Value::from(cipher));
    m.insert(Value::from("password"), Value::from(password));
    m.insert(Value::from("udp"), Value::from(true));
    Some(m)
}

fn parse_vmess(uri: &str) -> Option<Mapping> {
    let encoded = uri.strip_prefix("vmess://")?;
    let bytes = decode_b64_flexible(encoded)?;
    let obj: serde_json::Value = serde_json::from_slice(&bytes).ok()?;
    let server = obj.get("add").and_then(serde_json::Value::as_str)?.to_owned();
    let port = match obj.get("port")? {
        serde_json::Value::Number(n) => n.as_u64()? as u16,
        serde_json::Value::String(s) => s.parse::<u16>().ok()?,
        _ => return None,
    };
    let uuid = obj.get("id").and_then(serde_json::Value::as_str)?.to_owned();
    let alter_id = match obj.get("aid") {
        Some(serde_json::Value::Number(n)) => n.as_u64().unwrap_or(0),
        Some(serde_json::Value::String(s)) => s.parse::<u64>().unwrap_or(0),
        _ => 0,
    };
    let name = obj
        .get("ps")
        .and_then(serde_json::Value::as_str)
        .filter(|s| !s.is_empty())
        .unwrap_or(&server)
        .to_owned();

    let mut m = Mapping::new();
    m.insert(Value::from("name"), Value::from(name));
    m.insert(Value::from("type"), Value::from("vmess"));
    m.insert(Value::from("server"), Value::from(server));
    m.insert(Value::from("port"), Value::from(port));
    m.insert(Value::from("uuid"), Value::from(uuid));
    m.insert(Value::from("alterId"), Value::from(alter_id));
    m.insert(
        Value::from("cipher"),
        Value::from(obj.get("scy").and_then(serde_json::Value::as_str).unwrap_or("auto")),
    );
    m.insert(Value::from("udp"), Value::from(true));
    if obj.get("tls").and_then(serde_json::Value::as_str) == Some("tls") {
        m.insert(Value::from("tls"), Value::from(true));
    }
    if let Some(sni) = obj
        .get("sni")
        .and_then(serde_json::Value::as_str)
        .filter(|s| !s.is_empty())
    {
        m.insert(Value::from("servername"), Value::from(sni));
    }
    if let Some(net) = obj
        .get("net")
        .and_then(serde_json::Value::as_str)
        .filter(|s| !s.is_empty() && *s != "tcp")
    {
        m.insert(Value::from("network"), Value::from(net));
        if net == "ws" {
            let mut ws = Mapping::new();
            if let Some(path) = obj
                .get("path")
                .and_then(serde_json::Value::as_str)
                .filter(|s| !s.is_empty())
            {
                ws.insert(Value::from("path"), Value::from(path));
            }
            if let Some(host) = obj
                .get("host")
                .and_then(serde_json::Value::as_str)
                .filter(|s| !s.is_empty())
            {
                let mut headers = Mapping::new();
                headers.insert(Value::from("Host"), Value::from(host));
                ws.insert(Value::from("headers"), Value::Mapping(headers));
            }
            m.insert(Value::from("ws-opts"), Value::Mapping(ws));
        }
    }
    Some(m)
}

fn query_map(url: &Url) -> std::collections::HashMap<String, String> {
    url.query_pairs()
        .map(|(k, v)| (k.into_owned(), v.into_owned()))
        .collect()
}

fn parse_vless(uri: &str) -> Option<Mapping> {
    let url = Url::parse(uri).ok()?;
    let server = url.host_str()?.to_owned();
    let port = url.port().unwrap_or(443);
    let uuid = percent_decode_str(url.username()).decode_utf8_lossy().into_owned();
    if uuid.is_empty() {
        return None;
    }
    let q = query_map(&url);
    let mut m = Mapping::new();
    m.insert(
        Value::from("name"),
        Value::from(decode_fragment(&url).unwrap_or_else(|| server.clone())),
    );
    m.insert(Value::from("type"), Value::from("vless"));
    m.insert(Value::from("server"), Value::from(server));
    m.insert(Value::from("port"), Value::from(port));
    m.insert(Value::from("uuid"), Value::from(uuid));
    m.insert(Value::from("udp"), Value::from(true));

    let security = q.get("security").map_or("", String::as_str);
    if security == "tls" || security == "reality" {
        m.insert(Value::from("tls"), Value::from(true));
    }
    if let Some(sni) = q.get("sni").filter(|s| !s.is_empty()) {
        m.insert(Value::from("servername"), Value::from(sni.as_str()));
    }
    if let Some(flow) = q.get("flow").filter(|s| !s.is_empty()) {
        m.insert(Value::from("flow"), Value::from(flow.as_str()));
    }
    if let Some(fp) = q.get("fp").filter(|s| !s.is_empty()) {
        m.insert(Value::from("client-fingerprint"), Value::from(fp.as_str()));
    }
    if security == "reality" {
        let mut reality = Mapping::new();
        if let Some(pbk) = q.get("pbk").filter(|s| !s.is_empty()) {
            reality.insert(Value::from("public-key"), Value::from(pbk.as_str()));
        }
        if let Some(sid) = q.get("sid").filter(|s| !s.is_empty()) {
            reality.insert(Value::from("short-id"), Value::from(sid.as_str()));
        }
        if !reality.is_empty() {
            m.insert(Value::from("reality-opts"), Value::Mapping(reality));
        }
    }
    if let Some(net) = q.get("type").filter(|s| !s.is_empty() && s.as_str() != "tcp") {
        m.insert(Value::from("network"), Value::from(net.as_str()));
    }
    Some(m)
}

fn parse_trojan(uri: &str) -> Option<Mapping> {
    let url = Url::parse(uri).ok()?;
    let server = url.host_str()?.to_owned();
    let port = url.port().unwrap_or(443);
    let password = percent_decode_str(url.username()).decode_utf8_lossy().into_owned();
    if password.is_empty() {
        return None;
    }
    let q = query_map(&url);
    let mut m = Mapping::new();
    m.insert(
        Value::from("name"),
        Value::from(decode_fragment(&url).unwrap_or_else(|| server.clone())),
    );
    m.insert(Value::from("type"), Value::from("trojan"));
    m.insert(Value::from("server"), Value::from(server));
    m.insert(Value::from("port"), Value::from(port));
    m.insert(Value::from("password"), Value::from(password));
    m.insert(Value::from("udp"), Value::from(true));
    if let Some(sni) = q.get("sni").filter(|s| !s.is_empty()) {
        m.insert(Value::from("sni"), Value::from(sni.as_str()));
    }
    if q.get("allowInsecure").is_some_and(|v| v == "1" || v == "true") {
        m.insert(Value::from("skip-cert-verify"), Value::from(true));
    }
    Some(m)
}

fn parse_hysteria2(uri: &str) -> Option<Mapping> {
    let normalized = if let Some(rest) = uri.strip_prefix("hy2://") {
        format!("hysteria2://{rest}")
    } else {
        uri.to_owned()
    };
    let url = Url::parse(&normalized).ok()?;
    let server = url.host_str()?.to_owned();
    let port = url.port().unwrap_or(443);
    let password = percent_decode_str(url.username()).decode_utf8_lossy().into_owned();
    if password.is_empty() {
        return None;
    }
    let q = query_map(&url);
    let mut m = Mapping::new();
    m.insert(
        Value::from("name"),
        Value::from(decode_fragment(&url).unwrap_or_else(|| server.clone())),
    );
    m.insert(Value::from("type"), Value::from("hysteria2"));
    m.insert(Value::from("server"), Value::from(server));
    m.insert(Value::from("port"), Value::from(port));
    m.insert(Value::from("password"), Value::from(password));
    if let Some(sni) = q.get("sni").filter(|s| !s.is_empty()) {
        m.insert(Value::from("sni"), Value::from(sni.as_str()));
    }
    if q.get("insecure").is_some_and(|v| v == "1" || v == "true") {
        m.insert(Value::from("skip-cert-verify"), Value::from(true));
    }
    if let Some(obfs) = q.get("obfs").filter(|s| !s.is_empty()) {
        m.insert(Value::from("obfs"), Value::from(obfs.as_str()));
    }
    if let Some(obfs_pw) = q.get("obfs-password").filter(|s| !s.is_empty()) {
        m.insert(Value::from("obfs-password"), Value::from(obfs_pw.as_str()));
    }
    Some(m)
}

#[cfg(test)]
#[allow(clippy::expect_used)]
mod tests {
    use super::{copy_cvr_files, detect_clash_verge_rev_data, parse_share_links, unreadable_cvr_files};
    use base64::Engine as _;

    #[test]
    fn parses_ss_vmess_vless_trojan_and_hysteria2_links() {
        let vmess_json = r#"{"v":"2","ps":"VMess JP","add":"jp.example.com","port":"443","id":"11111111-1111-1111-1111-111111111111","aid":"0","net":"ws","tls":"tls","host":"jp.example.com","path":"/ws"}"#;
        let vmess_uri = format!(
            "vmess://{}",
            base64::engine::general_purpose::STANDARD.encode(vmess_json)
        );
        let ss_creds = base64::engine::general_purpose::STANDARD.encode("aes-256-gcm:secret");
        let input = format!(
            "ss://{ss_creds}@sg.example.com:8388#SS%20SG\n\
             {vmess_uri}\n\
             vless://22222222-2222-2222-2222-222222222222@us.example.com:443?security=reality&sni=example.com&pbk=abc#VLESS%20US\n\
             trojan://my-pass@hk.example.com:443?sni=hk.example.com#Trojan%20HK\n\
             hy2://hy-pass@uk.example.com:443?sni=uk.example.com&insecure=1#HY2%20UK\n\
             not-a-valid-link\n"
        );
        let parsed = parse_share_links(input).expect("share links parse");
        assert_eq!(parsed.count, 5);
        assert_eq!(parsed.skipped, 1);
        assert!(parsed.yaml.contains("SS SG"));
        assert!(parsed.yaml.contains("VMess JP"));
        assert!(parsed.yaml.contains("VLESS US"));
        assert!(parsed.yaml.contains("Trojan HK"));
        assert!(parsed.yaml.contains("HY2 UK"));
    }

    #[test]
    fn detects_and_copies_cvr_data_directory() {
        let src = tempfile::tempdir().expect("src tempdir");
        let dst = tempfile::tempdir().expect("dst tempdir");
        std::fs::create_dir_all(src.path().join("profiles")).expect("profiles dir");
        std::fs::write(src.path().join("profiles.yaml"), "current: p1\n").expect("profiles.yaml");
        std::fs::write(src.path().join("verge.yaml"), "language: zh\n").expect("verge.yaml");
        std::fs::write(src.path().join("profiles/p1.yaml"), "proxies: []\n").expect("p1.yaml");

        let summary =
            detect_clash_verge_rev_data(Some(src.path().to_string_lossy().into_owned())).expect("detect succeeds");
        assert!(summary.found);
        assert_eq!(summary.profile_count, 1);
        assert!(summary.has_profiles_yaml);
        assert!(summary.has_verge_config);

        let copied = copy_cvr_files(src.path(), dst.path()).expect("copy succeeds");
        assert_eq!(copied, 3);
        assert!(dst.path().join("profiles/p1.yaml").is_file());
    }

    #[tokio::test]
    async fn names_the_files_of_clash_verge_rev_it_cannot_read() {
        let src = tempfile::tempdir().expect("src tempdir");
        assert!(unreadable_cvr_files(src.path()).await.is_empty());
        std::fs::write(src.path().join("config.yaml"), "mixed-port: 7897\n").expect("config.yaml");
        assert!(unreadable_cvr_files(src.path()).await.is_empty());
        // One entry closed with the wrong bracket, a settings file that is a list.
        std::fs::write(src.path().join("profiles.yaml"), "current: p1\nitems: [\n").expect("profiles.yaml");
        std::fs::write(src.path().join("verge.yaml"), "- language: en\n").expect("verge.yaml");
        let problems = unreadable_cvr_files(src.path()).await;
        assert_eq!(problems.len(), 2, "{problems:?}");
        assert!(
            problems[0].starts_with("the profile list of Clash Verge Rev (profiles.yaml) cannot be read:"),
            "{}",
            problems[0]
        );
        assert!(
            problems[1].starts_with("the settings of Clash Verge Rev (verge.yaml) cannot be read:"),
            "{}",
            problems[1]
        );
    }
}
