# clash-kde

A single-process, native **KDE Plasma 6** proxy client combining the Rust proxy
backend ported from [Clash Verge Rev](https://github.com/clash-verge-rev/clash-verge-rev)
with a native **Kirigami / QML** user interface over **CXX-Qt 0.10**.

Licensed under **GPL-3.0-only** (see `LICENSE` and `NOTICE`).

## Highlights

- **Idiomatic KDE Plasma 6 UI** — native Breeze styling, a resizable `GlobalDrawer`
  whose footer shows the active profile, live download/upload rates and the
  egress IP in a status card (click it for history, totals and IP details),
  global toolbar (profile selector, `Rule` / `Global` / `Direct`, System Proxy &
  TUN switches), light/dark override via Qt 6 `QStyleHints::setColorScheme`,
  and `Kirigami.Addons.FormCard` settings.
- **English and 简体中文**, switched in Settings and applied live. The language
  also sets the process locale, so Chinese is drawn with Simplified glyphs and
  the toolkit's own strings (dialog buttons) follow; a language change takes
  full effect after a restart. `scripts/i18n-check.py` keeps every key
  translated in both languages.
- **Full feature parity with Clash Verge Rev** — Proxies (providers, delay test,
  chain mode), Profiles (URL import, share-link import, QR share, syntax-highlighted
  YAML/JS editor with inline validation, per-profile rules/proxies/groups and
  config/script extensions from the profile's context menu, global extensions,
  runtime viewer),
  Connections (live diffing, table with resizable column headers, detail dialog), Logs, Rules,
  Media Unlock checker, Privileged Service + TUN, DNS overwrite, Ports + probe,
  System Proxy (PAC/guard/bypass), Core switch/upgrade, Backup + WebDAV, and
  one-click **Import from Clash Verge Rev**.
- **First-class KDE integration**:
  - **StatusNotifierItem tray** (`ksni`) with dynamic submenus, state badges,
    custom PNG/ICO icons, and optional live transfer speed text.
  - **Wayland + X11 Global Shortcuts** via `org.kde.kglobalaccel`.
  - **Session D-Bus Control API** (`io.github.handewo.clash_kde`) + **`clash-kde-ctl`** CLI.
  - **Plasma 6 Panel Widget (Plasmoid)** (`packaging/plasmoid/io.github.handewo.clash_kde.applet`).
  - **Polkit policy** for `clash-verge-service` installation (`packaging/polkit/`).

## Building & Running

The build needs Qt 6.10 or newer with Kirigami, the `mold` linker and Rust
1.100 or newer (`rust-toolchain.toml` picks the version, `rustup` installs it).
On Ubuntu 26.04 these are the packages:

```sh
sudo apt install build-essential pkg-config cmake mold git \
    qt6-base-dev qt6-base-dev-tools qt6-declarative-dev qt6-declarative-dev-tools \
    qml6-module-org-kde-desktop qml6-module-org-kde-kirigami kirigami-addons-dev \
    qml6-module-org-kde-kitemmodels qml6-module-org-kde-quickcharts \
    qml6-module-org-kde-syntaxhighlighting qt6-wayland
```

```sh
# 1. Fetch mihomo sidecars, service helpers, and geodata into runtime/
scripts/fetch-runtime.sh

# 2. Build both binaries (clash-kde + clash-kde-ctl)
cargo build --release --locked --bins

# 3. Run (close Clash Verge Rev first — both share the single-core lock)
./target/release/clash-kde

# Or preview safely alongside Clash Verge Rev using the in-process mock core:
./target/debug/clash-kde --data-dir /tmp/clash-kde-demo --mock-mihomo
```

## Desktop, CLI & Plasma 6 Widget

```sh
# Install .desktop launcher (with clash:// deep-link handler) and icons for your user
scripts/install-dev-desktop.sh

# Install or upgrade the Plasma 6 panel widget
scripts/install-plasmoid.sh

# Control a running instance from any terminal or script
clash-kde-ctl status
clash-kde-ctl mode global
clash-kde-ctl proxy toggle
clash-kde-ctl groups
clash-kde-ctl select Proxy "Tokyo 01"
```

## Verification & Packaging

```sh
# Full verification: fmt, dependency pins, clippy -D warnings, tests, build,
# qmllint, packaging validators, Xvfb smoke screenshots, tray, D-Bus/CLI, notify
scripts/check.sh

# Build a Debian .deb package under build/pkg/
packaging/deb/build-deb.sh
```

Packaging recipes for Debian (`packaging/deb/`), Arch Linux (`packaging/arch/PKGBUILD`),
and Fedora/openSUSE (`packaging/rpm/clash-kde.spec`) are included under `packaging/`.
The complete list of packages CI installs for all of that is in
`.github/workflows/ci.yml`.
Note that packages declare a conflict with `clash-verge` because both applications
manage the same privileged `clash-verge-service` unit and single-core execution lock.

## Installing on Another Machine

The Debian package is for systems like the one it was built on. The binary needs
Qt 6.10 or newer, and the package names its dependencies as Ubuntu 26.04 and
Debian testing do, so that is where `apt` installs it. It is 64-bit x86 only, for
a processor with the x86-64-v2 instruction set (Intel's have it since 2009,
AMD's since 2013).

```sh
# here
cargo build --release --locked --bins
packaging/deb/build-deb.sh          # build/pkg/clash-kde_<version>_amd64.deb

# on the other machine
sudo apt install ./clash-kde_<version>_amd64.deb
```

Anywhere else with what "Building & Running" lists, a checkout builds and runs
as described there. Settings and profiles live in the data directory of the
machine that made them; "Backup & WebDAV" in the Settings carries them over.
