#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# Installs a development build into the current user's menus, so that Plasma
# shows the application with its name and icon.
#
#   scripts/install-dev-desktop.sh [--release] [--uninstall]
#
# Writes only under ~/.local (or $XDG_DATA_HOME): a desktop entry that starts
# the built binary from this checkout, and the icons from assets/icons/. No
# sudo. Nothing is copied; rebuilding the application is enough to update it.

set -euo pipefail

cd "$(dirname "$0")/.."

APP_ID="io.github.handewo.clash-kde"
PROFILE="debug"
UNINSTALL=false
for argument in "$@"; do
    case "$argument" in
        --release) PROFILE="release" ;;
        --uninstall) UNINSTALL=true ;;
        -h | --help)
            sed -n '4,14p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "install-dev-desktop: unknown option $argument" >&2
            exit 2
            ;;
    esac
done

DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
BINARY="$(pwd)/target/$PROFILE/clash-kde"

rm --force "$DATA_HOME/applications/$APP_ID.desktop"
rm --force "$DATA_HOME/icons/hicolor/"*"/apps/$APP_ID.png"
rm --force "$DATA_HOME/icons/hicolor/scalable/apps/$APP_ID.svg"
if $UNINSTALL; then
    echo "uninstalled $APP_ID from $DATA_HOME"
    exit 0
fi

if [ ! -x "$BINARY" ]; then
    echo "install-dev-desktop: $BINARY does not exist; build first" >&2
    exit 1
fi

mkdir --parents "$DATA_HOME/applications"
cat > "$DATA_HOME/applications/$APP_ID.desktop" <<ENTRY
[Desktop Entry]
Type=Application
Name=Clash KDE
Comment=Proxy client
Exec="$BINARY" %u
Icon=$APP_ID
Terminal=false
Categories=Network;
MimeType=x-scheme-handler/clash;x-scheme-handler/clash-verge;
ENTRY

for icon in assets/icons/clash-kde-*.png; do
    size="$(basename "$icon" .png)"
    size="${size##*-}"
    directory="$DATA_HOME/icons/hicolor/${size}x${size}/apps"
    mkdir --parents "$directory"
    cp "$icon" "$directory/$APP_ID.png"
done
mkdir --parents "$DATA_HOME/icons/hicolor/scalable/apps"
cp assets/icons/clash-kde.svg "$DATA_HOME/icons/hicolor/scalable/apps/$APP_ID.svg"

# Refresh the caches where the tools exist; a missing one only delays the update.
command -v update-desktop-database > /dev/null && update-desktop-database "$DATA_HOME/applications" || true
# A user hicolor directory usually has no index.theme, which makes this tool complain.
command -v gtk-update-icon-cache > /dev/null && gtk-update-icon-cache --force --quiet "$DATA_HOME/icons/hicolor" 2> /dev/null || true

echo "installed $APP_ID -> $BINARY"
echo "Log out and back in if the application menu does not show it yet."
