#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# Installs or upgrades the Clash KDE Plasma 6 panel widget for the current user.
#
#   scripts/install-plasmoid.sh [--uninstall]

set -euo pipefail

cd "$(dirname "$0")/.."

APPLET_ID="io.github.handewo.clash_kde.applet"
APPLET_DIR="packaging/plasmoid/$APPLET_ID"

if [ "${1:-}" = "--uninstall" ]; then
    kpackagetool6 --type Plasma/Applet --remove "$APPLET_ID"
    exit 0
fi

if kpackagetool6 --type Plasma/Applet --show "$APPLET_ID" > /dev/null 2>&1; then
    kpackagetool6 --type Plasma/Applet --upgrade "$APPLET_DIR"
else
    kpackagetool6 --type Plasma/Applet --install "$APPLET_DIR"
fi

echo "Installed Plasma 6 applet $APPLET_ID. Add 'Clash KDE' from Plasma's Add Widgets menu."
