// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

//! A throwaway end-to-end slice for milestone M0 of the plan.
//!
//! It starts the real core next to the built application, talks to it over its
//! unix socket, shows its traffic in the tray tooltip and toggles the KDE
//! system proxy — each of them once, to prove the layer works before the
//! backend is ported. Nothing here is meant to stay.
//!
//! ```sh
//! cargo run --example spike_core [-- path/to/verge-mihomo]
//! ```
//!
//! The run is isolated: the core's files and the `kioslaverc` it writes live in
//! a temporary directory (`XDG_CONFIG_HOME`), never in the real configuration.
//!
//! ```sh
//! cargo run --example spike_core -- --use-real-config
//! ```
//!
//! With `--use-real-config` the proxy setting goes into this user's real
//! `kioslaverc` instead: it is switched on, held for a few seconds so that a
//! running KDE application can be tried, and restored to what it was.

use kde_platform::tray::{Dispatch, MenuEntry, MenuItem, Tray, TrayEvent, TraySnapshot};
use mihomo_client::models::Traffic;
use mihomo_client::{Mihomo, MihomoContext, Protocol, StreamEvent, StreamSpec};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use sysproxy::Sysproxy;
use tokio::io::{AsyncBufReadExt, AsyncRead, BufReader};
use tokio::process::Command;
use tokio::sync::Notify;

/// How long `--use-real-config` leaves the proxy on.
const HOLD: Duration = Duration::from_secs(12);

/// How long the core gets to answer its first request.
const START_TIMEOUT: Duration = Duration::from_secs(5);
const TEST_URL: &str = "http://cp.cloudflare.com/generate_204";
const DEFAULT_BYPASS: &str = "localhost,127.0.0.1,192.168.0.0/16,10.0.0.0/8,172.16.0.0/12,::1";

/// Creates a directory that only this user may enter.
fn create_private_dir(path: &Path) -> std::io::Result<()> {
    use std::os::unix::fs::PermissionsExt;
    std::fs::create_dir_all(path)?;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o700))
}

/// Where this user's real configuration lives.
fn real_config_home() -> Result<PathBuf, String> {
    if let Some(home) = std::env::var_os("XDG_CONFIG_HOME") {
        return Ok(PathBuf::from(home));
    }
    std::env::var_os("HOME")
        .map(|home| PathBuf::from(home).join("config"))
        .ok_or_else(|| "neither XDG_CONFIG_HOME nor HOME is set".to_owned())
}

/// What a run found. Printed at the end; any failure makes the exit code 1.
#[derive(Default)]
struct Report {
    failures: Vec<String>,
    lines: Vec<String>,
}

impl Report {
    fn note(&mut self, line: impl Into<String>) {
        let line = line.into();
        eprintln!("spike: {line}");
        self.lines.push(line);
    }

    fn check(&mut self, name: &str, ok: bool, detail: impl std::fmt::Display) {
        let status = if ok { "ok  " } else { "FAIL" };
        self.note(format!("{status} {name}: {detail}"));
        let _ = std::io::Write::flush(&mut std::io::stderr());
        if !ok {
            self.failures.push(name.to_owned());
        }
    }
}

fn main() -> std::process::ExitCode {
    let mut report = Report::default();
    let use_real_config = std::env::args().any(|argument| argument == "--use-real-config");

    // The core's files live here for the run. Only this user may enter: the
    // controller socket inside is not protected by anything else.
    let root = std::env::temp_dir().join(format!("clash-kde-spike-{}", std::process::id()));
    if let Err(error) = create_private_dir(&root) {
        eprintln!("spike: could not create {}: {error}", root.display());
        return std::process::ExitCode::from(2);
    }

    let config_home = if use_real_config {
        eprintln!(
            "spike: --use-real-config: this changes the real proxy setting of this user \
             and restores it at the end"
        );
        match real_config_home() {
            Ok(home) => home,
            Err(error) => {
                eprintln!("spike: {error}");
                let _ = std::fs::remove_dir_all(&root);
                return std::process::ExitCode::from(2);
            }
        }
    } else {
        let isolated = root.join("config");
        if let Err(error) = create_private_dir(&isolated) {
            eprintln!("spike: could not create {}: {error}", isolated.display());
            let _ = std::fs::remove_dir_all(&root);
            return std::process::ExitCode::from(2);
        }
        // Before any other thread exists.
        // SAFETY: single-threaded here.
        unsafe {
            std::env::set_var("XDG_CONFIG_HOME", &isolated);
        }
        isolated
    };

    // The system proxy crate picks its KDE path from these.
    kde_platform::env::normalise_desktop_environment();
    let desktop = (
        std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default(),
        std::env::var("KDE_SESSION_VERSION").unwrap_or_default(),
    );
    report.note(format!("desktop seen by the proxy code: {desktop:?}"));

    let runtime = tokio::runtime::Builder::new_multi_thread()
        .worker_threads(2)
        .enable_all()
        .build()
        .expect("the runtime starts");
    let quit = Arc::new(Notify::new());

    let slice = run(&root, &config_home, use_real_config, Arc::clone(&quit), &mut report);
    if let Err(error) = runtime.block_on(slice) {
        report.check("slice ran", false, error);
    }
    drop(runtime);

    for line in &report.lines {
        println!("{line}");
    }
    let _ = std::fs::remove_dir_all(&root);
    if report.failures.is_empty() {
        println!("spike: PASS");
        std::process::ExitCode::SUCCESS
    } else {
        println!("spike: FAIL: {}", report.failures.join(", "));
        std::process::ExitCode::from(1)
    }
}

async fn run(
    root: &Path,
    config_home: &Path,
    use_real_config: bool,
    quit: Arc<Notify>,
    report: &mut Report,
) -> Result<(), Box<dyn std::error::Error>> {
    let core = core_path()?;
    report.note(format!("core: {}", core.display()));

    // ---- a port of our own: another proxy may hold the default one.
    let listener = std::net::TcpListener::bind("127.0.0.1:0")?;
    let port = listener.local_addr()?.port();
    drop(listener);
    let socket = root.join("verge-mihomo.sock");
    let config = root.join("config.yaml");
    std::fs::write(
        &config,
        format!(
            "mixed-port: {port}\n\
             allow-lan: false\n\
             mode: rule\n\
             log-level: info\n\
             external-controller: \"\"\n\
             external-controller-unix: {}\n\
             secret: spike-secret\n\
             proxies: []\n\
             proxy-groups: []\n\
             rules:\n  - MATCH,DIRECT\n",
            socket.display()
        ),
    )?;

    // ---- the core, as the backend will start it.
    // SAFETY: the mask is process-wide, and this is still before the first
    // spawn of the run.
    let previous_mask = unsafe { libc::umask(0o077) };
    let child = Command::new(&core)
        .arg("-d")
        .arg(root)
        .arg("-f")
        .arg(&config)
        .arg("-ext-ctl-unix")
        .arg(&socket)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .spawn();
    // SAFETY: as above.
    unsafe { libc::umask(previous_mask) };
    let mut child = child.map_err(|error| format!("could not start {}: {error}", core.display()))?;
    if let Some(stdout) = child.stdout.take() {
        tokio::spawn(drain(stdout));
    }
    if let Some(stderr) = child.stderr.take() {
        tokio::spawn(drain(stderr));
    }

    // ---- the client, over the unix socket.
    let socket_path = socket.to_string_lossy().into_owned();
    let probe = Duration::from_millis(400);
    let client = Mihomo::new(MihomoContext::new(
        Protocol::LocalSocket,
        None,
        None,
        None,
        Some(socket_path.clone()),
        probe,
        MihomoContext::build_client(&Protocol::LocalSocket, Some(&socket_path))?,
    ));
    let started = std::time::Instant::now();
    let mut version = None;
    while version.is_none() && started.elapsed() < START_TIMEOUT {
        if let Ok(found) = client.get_version().await {
            version = Some(found);
        } else {
            tokio::time::sleep(Duration::from_millis(100)).await;
        }
    }
    let version = version.ok_or("the core did not answer within the start timeout")?;
    report.check(
        "core answers over its unix socket",
        true,
        format!(
            "{} in {:?}, socket mode {:o}",
            version.version,
            started.elapsed(),
            mode(&socket)?
        ),
    );

    // ---- the tray, with the traffic in its tooltip.
    #[derive(Clone, Copy, PartialEq, Eq)]
    enum SpikeItem {
        Quit,
    }
    let make_snapshot = |tooltip: String| TraySnapshot {
        title: "Clash KDE (spike)".to_owned(),
        tooltip,
        menu: vec![MenuEntry::Item(MenuItem {
            id: SpikeItem::Quit,
            label: "Quit".to_owned(),
            enabled: true,
            checked: None,
            children: None,
            icon: Some(kde_platform::tray::MenuIcon::Theme("application-exit".to_owned())),
        })],
        ..Default::default()
    };
    let tray = Arc::new(
        Tray::spawn(
            clash_kde::identity(),
            make_snapshot("no traffic yet".to_owned()),
            Arc::new(move |event: TrayEvent<SpikeItem>| {
                if event == TrayEvent::MenuItem(SpikeItem::Quit) {
                    quit.notify_one();
                }
            }) as Dispatch<SpikeItem>,
        )
        .await?,
    );
    let fastest = Arc::new(Mutex::new((0u64, 0u64)));
    let (frames, peak) = {
        let tray = Arc::clone(&tray);
        let fastest = Arc::clone(&fastest);
        let mut subscription = client.subscribe(StreamSpec::Traffic).await?;
        let traffic = tokio::spawn(async move {
            let mut frames = 0u32;
            while let Some(event) = subscription.recv().await {
                let StreamEvent::Text(text) = event else {
                    break;
                };
                let Ok(frame) = serde_json::from_str::<Traffic>(&text) else {
                    continue;
                };
                frames += 1;
                // The peak so far, copied out so that no lock is held across
                // the await that follows.
                let (up, down) = {
                    let mut fastest = fastest.lock().unwrap();
                    fastest.0 = fastest.0.max(frame.up);
                    fastest.1 = fastest.1.max(frame.down);
                    *fastest
                };
                let _ = tray
                    .apply(make_snapshot(format!("up {}/s, down {}/s", rate(up), rate(down))))
                    .await;
            }
            frames
        });
        // ---- traffic through the proxy, as any application would send it.
        let http = reqwest::Client::builder()
            .proxy(reqwest::Proxy::all(format!("http://127.0.0.1:{port}"))?)
            .timeout(Duration::from_secs(8))
            .build()?;
        let mut reached = 0;
        for _ in 0..3 {
            match http.get(TEST_URL).send().await {
                Ok(_) => reached += 1,
                Err(error) => report.note(format!("request through the proxy failed: {error}")),
            }
            tokio::time::sleep(Duration::from_millis(300)).await;
        }
        tokio::time::sleep(Duration::from_millis(600)).await;
        client.clear_all_ws_connections();
        (traffic.await?, reached)
    };
    let (up, down) = *fastest.lock().unwrap();
    report.check("traffic frames arrive", frames > 0, format!("{frames} frames"));
    report.note(format!(
        "peak through the proxy: up {}/s, down {}/s",
        rate(up),
        rate(down)
    ));
    report.note(format!("requests through the proxy that got an answer: {peak}"));

    // ---- the rest of the API the UI will use.
    let rules = client.get_rules().await?;
    report.check(
        "rules are read",
        !rules.rules.is_empty(),
        format!("{} rules", rules.rules.len()),
    );
    let running = client.get_base_config().await?;
    report.check(
        "the running config is read",
        running.mode == mihomo_client::models::ClashMode::Rule,
        format!("mode {}", running.mode),
    );

    // ---- the system proxy, watched for the change notification KDE sends.
    let connection = zbus::Connection::session().await?;
    let rule = zbus::MatchRule::builder().msg_type(zbus::message::Type::Signal).build();
    let mut signals = zbus::MessageStream::for_match_rule(rule, &connection, None).await?;
    let seen = Arc::new(Mutex::new(Vec::new()));
    let watcher = {
        let seen = Arc::clone(&seen);
        tokio::spawn(async move {
            use futures_util::StreamExt;
            while let Some(Ok(message)) = signals.next().await {
                let header = message.header();
                let text = format!(
                    "{} {} {}{}",
                    header.sender().map(|s| s.to_string()).unwrap_or_default(),
                    header.path().map(|p| p.as_str().to_owned()).unwrap_or_default(),
                    header.interface().map(|i| i.to_string()).unwrap_or_default(),
                    header.member().map(|m| format!("::{m}")).unwrap_or_default(),
                );
                // Only what has to do with configuration; the bus is busy.
                if text.to_ascii_lowercase().contains("config") || text.to_ascii_lowercase().contains("kded") {
                    seen.lock().unwrap().push(text);
                }
            }
        })
    };

    // What the settings were, so that `--use-real-config` can put them back.
    let previous = read_kioslaverc().await?;
    let was_on = previous.get("ProxyType").is_some_and(|value| value == "1");
    let kioslaverc = config_home.join("kioslaverc");
    let proxy = Sysproxy {
        enable: true,
        host: "127.0.0.1".to_owned(),
        port,
        bypass: DEFAULT_BYPASS.to_owned(),
    };
    let first = proxy.set_system_proxy();
    report.note(format!("setting the proxy without a kioslaverc: {first:?}"));
    let needs_file = first.is_err();
    if needs_file {
        std::fs::write(&kioslaverc, "")?;
    }
    proxy.set_system_proxy()?;
    let raw = read_kioslaverc().await?;
    report.check(
        "kioslaverc says the proxy is on",
        raw.get("ProxyType").is_some_and(|value| value == "1")
            && raw
                .get("httpProxy")
                .is_some_and(|value| value.contains(&port.to_string())),
        format!("{raw:?}"),
    );
    let read_back = Sysproxy::get_system_proxy();
    report.check(
        "the proxy reads back as enabled",
        matches!(&read_back, Ok(found) if found.enable && found.port == port),
        format!("{read_back:?}"),
    );

    if use_real_config {
        report.note(format!(
            "the proxy is ON now, for {} s: open a page in a running KDE application",
            HOLD.as_secs()
        ));
        tokio::time::sleep(HOLD).await;
    }

    // Back to what it was: off in the isolated run, the earlier state of the
    // real one. The switch first, then the addresses: setting the switch
    // writes the addresses of this run's core, which is about to be gone.
    let restore = Sysproxy {
        enable: was_on,
        ..proxy.clone()
    };
    restore.set_system_proxy()?;
    restore_addresses(&previous).await?;
    let raw = read_kioslaverc().await?;
    let same = KEYS.iter().all(|key| {
        let (now, before) = (raw[*key].trim(), previous[*key].trim());
        if *key == "ProxyType" {
            (now == "1") == (before == "1")
        } else {
            now == before
        }
    });
    report.check(
        "kioslaverc is back to the earlier state",
        same,
        format!("now: {raw:?}, before: {previous:?}"),
    );
    tokio::time::sleep(Duration::from_millis(500)).await;
    // The monitor has to be shown working, or "nothing arrived" would mean
    // little: send the kind of signal KDE's configuration classes use.
    connection
        .emit_signal(
            Option::<&str>::None,
            "/KConfig",
            "org.kde.KConfig",
            "configChanged",
            &("kioslaverc",),
        )
        .await?;
    tokio::time::sleep(Duration::from_millis(300)).await;
    watcher.abort();
    let seen = seen.lock().unwrap().clone();
    let synthetic = "org.kde.KConfig::configChanged";
    report.check(
        "the signal monitor sees a configuration-change signal",
        seen.iter().any(|line| line.contains(synthetic)),
        format!("{} signals seen in total", seen.len()),
    );
    let others: Vec<&String> = seen.iter().filter(|line| !line.contains(synthetic)).collect();
    report.note(format!(
        "configuration-related signals while the proxy was toggled: {others:?}"
    ));
    report.check(
        "no kioslaverc has to exist beforehand",
        !needs_file,
        format!("the first attempt failed: {needs_file}"),
    );

    // ---- a clean stop.
    tray.shutdown().await;
    child.kill().await?;
    let status = child.wait().await?;
    report.check("the core stops when asked", !status.success(), format!("{status}"));
    Ok(())
}

/// Prints what the core says, line by line.
async fn drain(stream: impl AsyncRead + Unpin + Send + 'static) {
    let mut lines = BufReader::new(stream).lines();
    while let Ok(Some(line)) = lines.next_line().await {
        eprintln!("[core] {line}");
    }
}

/// The core next to the built application, unless a path was given.
fn core_path() -> Result<PathBuf, Box<dyn std::error::Error>> {
    // The first argument that is not an option.
    if let Some(path) = std::env::args().skip(1).find(|argument| !argument.starts_with("--")) {
        return Ok(PathBuf::from(path));
    }
    Ok(Path::new(env!("CARGO_MANIFEST_DIR")).join("target/debug/verge-mihomo"))
}

fn mode(path: &Path) -> std::io::Result<u32> {
    use std::os::unix::fs::PermissionsExt;
    Ok(std::fs::metadata(path)?.permissions().mode() & 0o777)
}

/// A rate for people: bytes, kibibytes or mebibytes per second.
fn rate(bytes: u64) -> String {
    match bytes {
        0..=1023 => format!("{bytes} B"),
        1024..=1_048_575 => format!("{:.1} KiB", bytes as f64 / 1024.0),
        _ => format!("{:.1} MiB", bytes as f64 / 1_048_576.0),
    }
}

/// The proxy group of the isolated `kioslaverc`, key by key.
/// The keys of the proxy group this slice changes.
const KEYS: [&str; 5] = ["ProxyType", "httpProxy", "httpsProxy", "socksProxy", "NoProxyFor"];

/// Puts the proxy addresses and the bypass list back, key by key. An empty
/// earlier value means the key was not set.
async fn restore_addresses(
    previous: &std::collections::HashMap<String, String>,
) -> Result<(), Box<dyn std::error::Error>> {
    for key in KEYS.into_iter().skip(1) {
        let value = previous[key].trim();
        let mut command = Command::new("kwriteconfig6");
        command.args(["--file", "kioslaverc", "--group", "Proxy Settings", "--key", key]);
        if value.is_empty() {
            command.arg("--delete");
        } else {
            command.arg(value);
        }
        command.status().await?;
    }
    Ok(())
}

async fn read_kioslaverc() -> Result<std::collections::HashMap<String, String>, Box<dyn std::error::Error>> {
    let mut values = std::collections::HashMap::new();
    for key in KEYS {
        let output = Command::new("kreadconfig6")
            .args(["--file", "kioslaverc", "--group", "Proxy Settings", "--key", key])
            .output()
            .await?;
        values.insert(
            key.to_owned(),
            String::from_utf8_lossy(&output.stdout).trim().to_owned(),
        );
    }
    Ok(values)
}
