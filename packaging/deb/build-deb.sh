#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# Packages a release (or debug with --debug) build of clash-kde into a .deb
# under build/pkg/.
#
#   packaging/deb/build-deb.sh [--debug]

set -euo pipefail

cd "$(dirname "$0")/../.."

PROFILE="release"
for arg in "$@"; do
    case "$arg" in
        --debug) PROFILE="debug" ;;
        *) echo "build-deb.sh: unknown option $arg" >&2; exit 2 ;;
    esac
done

VERSION="$(awk -F'"' '/^version =/{print $2; exit}' Cargo.toml)"
ARCH="$(dpkg --print-architecture)"
# The QML files are compiled ahead of time into the binary, which ties it to
# the minor version of Qt it was built with: Qt 6.11 does not load a binary
# made with Qt 6.10. The package asks for that version, and for no newer one.
if ! QT_VERSION="$(pkg-config --modversion Qt6Core)"; then
    echo "build-deb.sh: pkg-config cannot tell the version of Qt6Core" >&2
    exit 1
fi
QT_MINOR="${QT_VERSION%.*}"
QT_NEXT="${QT_MINOR%.*}.$(( ${QT_MINOR##*.} + 1 ))"
OUT_DIR="build/pkg"
STAGE="$(mktemp -d)"
chmod 755 "$STAGE"
trap 'rm -rf "$STAGE"' EXIT

APP_BIN="target/$PROFILE/clash-kde"
CTL_BIN="target/$PROFILE/clash-kde-ctl"
if [ ! -x "$APP_BIN" ] || [ ! -x "$CTL_BIN" ]; then
    echo "build-deb.sh: build $APP_BIN and $CTL_BIN first" >&2
    exit 1
fi

install -Dm755 "$APP_BIN" "$STAGE/usr/lib/clash-kde/clash-kde"
install -Dm755 "$CTL_BIN" "$STAGE/usr/bin/clash-kde-ctl"
mkdir -p "$STAGE/usr/bin"
ln -s ../lib/clash-kde/clash-kde "$STAGE/usr/bin/clash-kde"

# Sidecar binaries & geodata when fetched into runtime/
if [ -d runtime/bin ]; then
    for bin in verge-mihomo verge-mihomo-alpha clash-verge-service clash-verge-service-install clash-verge-service-uninstall; do
        if [ -f "runtime/bin/$bin" ]; then
            install -Dm755 "runtime/bin/$bin" "$STAGE/usr/lib/clash-kde/$bin"
        fi
    done
fi
if [ -d runtime/resources ]; then
    for res in runtime/resources/*; do
        [ -f "$res" ] && install -Dm644 "$res" "$STAGE/usr/share/clash-kde/$(basename "$res")"
    done
fi

install -Dm644 packaging/linux/io.github.handewo.clash-kde.desktop \
    "$STAGE/usr/share/applications/io.github.handewo.clash-kde.desktop"
install -Dm644 packaging/linux/io.github.handewo.clash-kde.metainfo.xml \
    "$STAGE/usr/share/metainfo/io.github.handewo.clash-kde.metainfo.xml"
install -Dm644 packaging/polkit/io.github.handewo.clash-kde.service.policy \
    "$STAGE/usr/share/polkit-1/actions/io.github.handewo.clash-kde.service.policy"

for icon in assets/icons/clash-kde-*.png; do
    size="$(basename "$icon" .png)"
    size="${size##*-}"
    install -Dm644 "$icon" "$STAGE/usr/share/icons/hicolor/${size}x${size}/apps/io.github.handewo.clash-kde.png"
done
install -Dm644 assets/icons/clash-kde.svg \
    "$STAGE/usr/share/icons/hicolor/scalable/apps/io.github.handewo.clash-kde.svg"

mkdir -p "$STAGE/usr/share/plasma/plasmoids"
cp -r packaging/plasmoid/io.github.handewo.clash_kde.applet "$STAGE/usr/share/plasma/plasmoids/"
chmod -R a+rX,go-w "$STAGE/usr/share/plasma"

install -Dm644 LICENSE "$STAGE/usr/share/doc/clash-kde/copyright"
install -Dm644 NOTICE "$STAGE/usr/share/doc/clash-kde/NOTICE"

mkdir -p "$STAGE/DEBIAN"
# Everything the application needs at run time, under the names Ubuntu 26.04
# uses (older releases name the QML modules differently): the QML modules its
# QML files import; the plugins and icon theme without which it cannot open a
# window or draw an icon; the certificate roots it reads when it builds the
# client for its core; KDE's configuration library, through which a theme set
# to Light or Dark keeps its colours, and its configuration tool, without
# which it cannot switch the system proxy off, and so cannot stop its core;
# and Qt's D-Bus library, through which it tells the platform theme that the
# colours changed. The two package names for the Qt core are those of the
# releases with and without the "t64" suffix.
cat > "$STAGE/DEBIAN/control" <<CONTROL
Package: clash-kde
Version: ${VERSION}
Section: net
Priority: optional
Architecture: ${ARCH}
Maintainer: clash-kde contributors <noreply@github.com>
Depends: libqt6core6 (>= ${QT_MINOR}) | libqt6core6t64 (>= ${QT_MINOR}),
 libqt6core6 (<< ${QT_NEXT}) | libqt6core6t64 (<< ${QT_NEXT}),
 libqt6gui6 | libqt6gui6t64,
 libqt6qml6,
 libqt6quick6,
 qt6-qpa-plugins,
 qt6-wayland,
 qt6-svg-plugins,
 breeze-icon-theme,
 ca-certificates,
 libkf6configcore6,
 libkf6config-bin,
 libqt6dbus6,
 qml6-module-qtcore,
 qml6-module-qtquick,
 qml6-module-qtquick-controls,
 qml6-module-qtquick-layouts,
 qml6-module-qtquick-dialogs,
 qml6-module-org-kde-desktop,
 qml6-module-org-kde-kirigami,
 qml6-module-org-kde-kirigamiaddons-formcard,
 qml6-module-org-kde-quickcharts,
 qml6-module-org-kde-syntaxhighlighting
Conflicts: clash-verge
Description: Native KDE Plasma 6 proxy client powered by Mihomo
 Single-process Rust + CXX-Qt + Kirigami proxy client porting the features of
 Clash Verge Rev to native KDE Plasma 6, including a Plasma panel widget,
 session D-Bus CLI (clash-kde-ctl), KGlobalAccel global shortcuts, and
 StatusNotifierItem tray integration.
 .
 Conflicts with clash-verge because both applications share the privileged
 clash-verge-service unit and system-wide single-core execution lock.
CONTROL

mkdir -p "$OUT_DIR"
DEB_PATH="$OUT_DIR/clash-kde_${VERSION}_${ARCH}.deb"
dpkg-deb --root-owner-group --build "$STAGE" "$DEB_PATH"
echo "Built $DEB_PATH"
