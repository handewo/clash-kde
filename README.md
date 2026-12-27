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
  TUN switches), a theme that follows Plasma or is Breeze Light or Breeze Dark
  throughout the window whatever the session's colours (pages, icons, menus
  and dialogs alike), and `Kirigami.Addons.FormCard` settings.
- **The 14 languages Clash Verge Rev offers**, each under its own name in
  Settings: English, Русский, 简体中文, فارسی, Татарча, Bahasa Indonesia,
  العربية, 한국어, Türkçe, Deutsch, Español, 日本語, 繁體中文 and Português,
  switched live, and **Follow system**, which shows whichever of them the
  system's locale names (a new configuration starts with it; the tray menu
  and the notifications follow). Clash Verge Rev's own translations come with
  its locale files; the strings this application adds are translated into all
  14, and `scripts/i18n-check.py` keeps every key translated in every
  language. A language also sets the process locale, so Chinese is drawn with
  the glyphs of its script and the toolkit's own strings (dialog buttons)
  follow; a language change takes full effect after a restart. The layout
  follows the language: Arabic and Persian are laid out from the right, every
  other language from the left.
- **Full feature parity with Clash Verge Rev** — Proxies (providers, delay test,
  chain mode), Profiles (URL import, share-link import, QR share, syntax-highlighted
  YAML/JS editor with inline validation, per-profile rules/proxies/groups and
  config/script extensions from the profile's context menu, global extensions,
  runtime viewer),
  Connections (live diffing, table with resizable column headers, detail dialog), Logs, Rules,
  Media Unlock checker, Privileged Service + TUN, DNS overwrite, Ports + probe,
  System Proxy (PAC/guard/bypass), Core switch/upgrade, Backup + WebDAV, and
  one-click **Import from Clash Verge Rev** (which restarts the application to
  put the imported profiles and settings in force).
- **First-class KDE integration**:
  - **StatusNotifierItem tray** (`ksni`) with radio buttons for the outbound
    modes, a submenu for the profiles, entries for restarting and for the
    configuration and log directories, an icon beside every entry of the main menu, state
    badges, custom PNG/ICO icons, and optional live transfer speed text.
  - **Wayland + X11 Global Shortcuts** via `org.kde.kglobalaccel`.
  - **Session D-Bus Control API** (`io.github.handewo.clash_kde`) + **`clash-kde-ctl`** CLI.
  - **Plasma 6 Panel Widget (Plasmoid)** (`packaging/plasmoid/io.github.handewo.clash_kde.applet`).
  - **Polkit policy** for `clash-verge-service` installation (`packaging/polkit/`).

## Building & Running

The build needs Qt 6.10 or newer with Kirigami, KDE Frameworks' configuration
library (the theme setting keeps its colours through it), the `mold` linker
and Rust 1.100 or newer (`rust-toolchain.toml` picks the version, `rustup`
installs it). On Ubuntu 26.04 these are the packages:

```sh
sudo apt install build-essential pkg-config cmake mold git \
    qt6-base-dev qt6-base-dev-tools qt6-declarative-dev qt6-declarative-dev-tools \
    qml6-module-org-kde-desktop qml6-module-org-kde-kirigami kirigami-addons-dev \
    qml6-module-org-kde-kitemmodels qml6-module-org-kde-quickcharts \
    qml6-module-org-kde-syntaxhighlighting qt6-wayland libkf6config-dev
```

(`kf6-kconfig-devel` on Fedora and RHEL, `kconfig` on Arch.)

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

# A Debian .deb package under build/pkg/
packaging/deb/build-deb.sh

# An .rpm for Fedora or RHEL under build/pkg/ (needs rpmbuild: dnf install rpm-build)
packaging/rpm/build-rpm.sh
```

Packaging recipes for Debian and Ubuntu (`packaging/deb/`), Arch Linux
(`packaging/arch/PKGBUILD`) and Fedora and RHEL (`packaging/rpm/`) are included
under `packaging/`. The complete list of packages CI installs for all of that is in
`.github/workflows/ci.yml`.
Note that packages declare a conflict with `clash-verge` because both applications
manage the same privileged `clash-verge-service` unit and single-core execution lock.

## Installing on Another Machine

Build the package on the system it is for. The QML files are compiled ahead of
time into the binary, against the Qt of the machine it is built on, and that
interface is private to each Qt build: a binary made with Ubuntu's Qt 6.10 does
not load with Fedora's Qt 6.10, which labels it differently, nor with Qt 6.11.
Both recipes therefore name the Qt minor version the binary was built with, and
the package manager refuses the package anywhere else instead of installing a
binary that cannot start.

```sh
# Debian and Ubuntu: build/pkg/clash-kde_<version>_<arch>.deb
cargo build --release --locked --bins
packaging/deb/build-deb.sh
# on the other machine
sudo apt install ./clash-kde_<version>_<arch>.deb

# Fedora 45, and RHEL 10 or Fedora 44 (one package for those two):
# build/pkg/clash-kde-<version>-<release>.<dist>.<arch>.rpm
cargo build --release --locked --bins
packaging/rpm/build-rpm.sh
# on the other machine
sudo dnf install ./clash-kde-<version>-<release>.<dist>.<arch>.rpm
```

Fedora 44 and 45 have the Qt for it, and so has RHEL 10.3 with EPEL and its
clones (AlmaLinux, Rocky), which use Fedora's package names. The RPM comes in
two kinds, one per minor version of Qt. Fedora 44 and RHEL 10 have Qt 6.10, so
the package built on RHEL 10 runs on both: it asks for nothing newer than
RHEL 10 has, and Fedora 44 has all of that too. The package built on Fedora 45,
with Qt 6.11, runs on Fedora 45 only. On Fedora and on
RHEL take Rust from rustup: the distribution's is older than 1.100. Fedora 43
and the releases before it do not have the Qt. The package
is for the kind of machine it was built on: x86-64 on an x86-64 machine, where
the core needs a processor with the x86-64-v2 instruction set (Intel's have it
since 2009, AMD's since 2013); arm64 on an arm64 machine, for which
`scripts/fetch-runtime.sh` takes the core and the service by itself. Anywhere
else with what "Building & Running" lists, a checkout builds and runs as
described there. Settings and profiles live in the data directory of the
machine that made them; "Backup & WebDAV" in the Settings carries them over.

A theme set to Light or Dark keeps the colours of the scheme in the
application's own configuration file, `~/.config/clash-kderc`, where they
rank above the session's and are in force before the window exists; "Follow
Plasma" takes them out again. The file is the application's, like the window's
saved size beside it.
