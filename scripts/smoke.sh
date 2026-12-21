#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# Headless self-test of the UI.
#
#   scripts/smoke.sh [OUTPUT_DIR] [--offscreen] [--dark]
#
# Builds, runs `clash-kde --smoke` without a display and leaves screenshots
# plus report.json in OUTPUT_DIR (default: build/smoke), once in English, once
# in Simplified Chinese under zh/ and once in Arabic under ar/ (a right-to-left
# locale, where the layout is checked on staying left-to-right): one per page
# (<page>.png), the pages
# with a filter bar at the smallest window size (narrow-<page>-<sidebar>.png,
# where no control may be cut off; narrow-connections-<sidebar>-after.png shows
# the Connections table after a line was dragged there, or scrolled when even
# its narrowest columns do not fit), the Proxies cards in five columns
# (proxies-5-columns.png), on "Automatic" in a wide window
# (proxies-automatic-wide.png) and the traffic popover with the IP details
# (popover-traffic.png). The exit code is the application's:
# 0 pass, 1 a failed check, 2 timeout, 3 the UI never loaded.
#
# With Xvfb the window is rendered through the real OpenGL path (Mesa software
# rasteriser), which is what a session shows. --offscreen, or the fallback when
# Xvfb is missing, uses Qt's software renderer: layout and text are right, but
# not effects that need a GPU.
#
# The application runs on a session bus of its own (dbus-run-session with
# dbus-check-session.conf), so its tray entry does not show up in the session
# and nothing of the session is started for it.
#
# --dark renders with the Breeze Dark colour scheme, as a session in dark mode
# shows the application. Give such a run its own OUTPUT_DIR, for example
#   scripts/smoke.sh build/smoke-dark --dark

set -euo pipefail

SELF="$(readlink -f "$0")"
cd "$(dirname "$SELF")/.."

if [[ -z "${CLASH_KDE_CHECK_PRIVATE_BUS:-}" ]]; then
    if ! command -v dbus-run-session > /dev/null; then
        echo "smoke.sh: dbus-run-session is needed to run on a private session bus, using the session bus instead" >&2
    else
        export CLASH_KDE_CHECK_PRIVATE_BUS=1
        exec dbus-run-session --config-file=scripts/dbus-check-session.conf -- "$SELF" "$@"
    fi
fi

OUTPUT_DIR="build/smoke"
PLATFORM_MODE=""
DARK=false
for argument in "$@"; do
    case "$argument" in
        --offscreen) PLATFORM_MODE="offscreen" ;;
        --dark) DARK=true ;;
        -h | --help)
            # The leading comment block, without its first three lines.
            sed -n '4,/^$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        -*)
            echo "smoke.sh: unknown option $argument" >&2
            exit 2
            ;;
        *)
            OUTPUT_DIR="$argument"
            ;;
    esac
done

cargo build --bin clash-kde

# Qt and the tray talk to the session bus; a non-login shell may not export it.
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}"

# --dark: KDE's platform theme takes the palette from kdeglobals, so every run
# gets a data directory of its own with the shipped Breeze Dark scheme in it.
# Without that platform theme the window stays light.
DARK_DIRS=()
DARK_ARGS=()
if $DARK; then
    export QT_QPA_PLATFORMTHEME=kde
fi

new_dark_run() {
    DARK_ARGS=()
    if $DARK; then
        local dir
        dir="$(mktemp -d)"
        mkdir --parents "$dir/config"
        cat /usr/share/color-schemes/BreezeDark.colors > "$dir/config/kdeglobals"
        DARK_DIRS+=("$dir")
        DARK_ARGS=(--data-dir "$dir")
    fi
}

mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"
rm --force "$OUTPUT_DIR"/*.png "$OUTPUT_DIR"/report.json

args=(--smoke --screenshot-dir "$OUTPUT_DIR" --exit-after "${SMOKE_TIMEOUT:-60}")

run_app() {
    if [ "$PLATFORM_MODE" != "offscreen" ] && command -v xvfb-run > /dev/null; then
        xvfb-run --auto-servernum --server-args="-screen 0 1920x1080x24" \
            env QT_QPA_PLATFORM=xcb ./target/debug/clash-kde "$@"
    else
        [ "$PLATFORM_MODE" = "offscreen" ] || echo "smoke.sh: no Xvfb, using Qt's offscreen platform" >&2
        QT_QPA_PLATFORM=offscreen ./target/debug/clash-kde "$@"
    fi
}

new_dark_run
run_app "${args[@]}" "${DARK_ARGS[@]}"

# The same run in Simplified Chinese: zh/*.png show the translation and the
# CJK glyphs, so a review of the screenshots covers both languages.
mkdir -p "$OUTPUT_DIR/zh"
rm --force "$OUTPUT_DIR"/zh/*.png "$OUTPUT_DIR"/zh/report.json
new_dark_run
run_app --smoke --screenshot-dir "$OUTPUT_DIR/zh" --smoke-lang zh --exit-after "${SMOKE_TIMEOUT:-60}" "${DARK_ARGS[@]}"

# And in Arabic. Its locale makes Qt mirror an application at start-up, so this
# run is where the layout is checked on staying left-to-right; every run cycles
# through all the languages the Settings offer.
mkdir -p "$OUTPUT_DIR/ar"
rm --force "$OUTPUT_DIR"/ar/*.png "$OUTPUT_DIR"/ar/report.json
new_dark_run
run_app --smoke --screenshot-dir "$OUTPUT_DIR/ar" --smoke-lang ar --exit-after "${SMOKE_TIMEOUT:-60}" "${DARK_ARGS[@]}"

# Verify saved window geometry is restored on a subsequent launch.
GEOM_DIR="$(mktemp -d)"
trap 'rm -rf "$GEOM_DIR" "${DARK_DIRS[@]}"' EXIT
mkdir -p "$GEOM_DIR/config/clash-kde" "$GEOM_DIR/out"
if $DARK; then
    cat /usr/share/color-schemes/BreezeDark.colors > "$GEOM_DIR/config/kdeglobals"
fi
cat > "$GEOM_DIR/config/clash-kde/clash-kde.conf" <<'EOF'
[window]
savedWidth=880
savedHeight=610
EOF
run_app --smoke --data-dir "$GEOM_DIR" --screenshot-dir "$GEOM_DIR/out" --exit-after "${SMOKE_TIMEOUT:-60}"
python3 - "$GEOM_DIR/out/main.png" <<'EOF'
import struct, sys
data = open(sys.argv[1], "rb").read(24)
assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
width, height = struct.unpack(">II", data[16:24])
assert (width, height) == (880, 610), f"expected restored geometry 880x610, got {width}x{height}"
print(f"SMOKE: geometry restore verified ({width}x{height})")
EOF
