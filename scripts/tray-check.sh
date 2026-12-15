#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# Checks the system tray icon over D-Bus, without a display.
#
#   scripts/tray-check.sh
#
# Starts the application on Qt's offscreen platform, waits for its
# StatusNotifierItem to be registered, reads back the properties a tray host
# would read, clicks "Open" (the application must keep running) and "Quit" (it
# must exit with 0).
#
# Runs on a session bus of its own (dbus-run-session with
# dbus-check-session.conf), so an instance that is running in the session keeps
# its tray entry and control name and nothing of the session is started over
# this one.
#
# Exit code: 0 pass, 1 a check failed, 2 the tray never registered.

set -uo pipefail

SELF="$(readlink -f "$0")"
cd "$(dirname "$SELF")/.."

if [[ -z "${CLASH_KDE_CHECK_PRIVATE_BUS:-}" ]]; then
    if ! command -v dbus-run-session > /dev/null; then
        echo "tray-check: FAIL: dbus-run-session is needed to run on a private session bus" >&2
        exit 1
    fi
    export CLASH_KDE_CHECK_PRIVATE_BUS=1
    exec dbus-run-session --config-file=scripts/dbus-check-session.conf -- "$SELF" "$@"
fi

export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}"
export QT_QPA_PLATFORM=offscreen
export LANG=en_US.UTF-8
export LC_ALL=en_US.UTF-8

BIN=./target/debug/clash-kde
TMPDIR=$(mktemp -d)
fail() {
    echo "tray-check: FAIL: $*" >&2
    exit 1
}

"$BIN" --data-dir "$TMPDIR" --no-core 2> /tmp/clash-kde-tray-check.stderr &
APP_PID=$!
cleanup() {
    kill "$APP_PID" 2> /dev/null
    wait "$APP_PID" 2> /dev/null
    rm -rf "$TMPDIR"
}
trap cleanup EXIT

ITEM="org.kde.StatusNotifierItem-${APP_PID}-1"
INTERFACE=org.kde.StatusNotifierItem
MENU=com.canonical.dbusmenu

for _ in $(seq 1 100); do
    busctl --user list --no-pager 2> /dev/null | grep -q "^$ITEM " && break
    kill -0 "$APP_PID" 2> /dev/null || fail "the application exited early"
    sleep 0.1
done
busctl --user list --no-pager 2> /dev/null | grep -q "^$ITEM " || {
    echo "tray-check: FAIL: $ITEM never registered" >&2
    exit 2
}
echo "registered: $ITEM"

property() {
    busctl --user get-property "$ITEM" /StatusNotifierItem "$INTERFACE" "$1" 2>&1
}

expect_property() {
    local name=$1 expected=$2 actual
    actual=$(property "$name")
    [[ "$actual" == *"$expected"* ]] || fail "$name is $actual, expected it to contain $expected"
    echo "ok: $name contains $expected"
}

expect_property Id "io.github.handewo.clash-kde.tray"
expect_property Title "Clash KDE"
expect_property Status "Active"
expect_property Menu "/MenuBar"
# Two images: 22x22 and 44x44, four bytes per pixel.
ICON=$(property IconPixmap)
[[ "$ICON" == "a(iiay) 2 22 22 1936 "* || "$ICON" == *"44 44 7744"* ]] ||
    fail "IconPixmap does not carry the 22x22 and 44x44 images: ${ICON:0:60}"
echo "ok: IconPixmap carries a 22x22 and a 44x44 image"

busctl --user call --json=short "$ITEM" /MenuBar "$MENU" GetLayout -- iias 0 -1 0 |
    scripts/tray-menu.py || fail "could not read the menu layout"
OPEN=$(busctl --user call --json=short "$ITEM" /MenuBar "$MENU" GetLayout -- iias 0 -1 0 |
    scripts/tray-menu.py "Dashboard") || fail "no Dashboard item"
busctl --user call --json=short "$ITEM" /MenuBar "$MENU" GetLayout -- iias 0 -1 0 |
    scripts/tray-menu.py "System Proxy" > /dev/null || fail "no System Proxy item"
busctl --user call --json=short "$ITEM" /MenuBar "$MENU" GetLayout -- iias 0 -1 0 |
    scripts/tray-menu.py "TUN Mode" > /dev/null || fail "no TUN Mode item"
QUIT=$(busctl --user call --json=short "$ITEM" /MenuBar "$MENU" GetLayout -- iias 0 -1 0 |
    scripts/tray-menu.py "Exit") || fail "no Exit item"

busctl --user call "$ITEM" /StatusNotifierItem "$INTERFACE" Activate -- ii 0 0 > /dev/null ||
    fail "Activate was rejected"
sleep 1
kill -0 "$APP_PID" 2> /dev/null || fail "the application exited on Activate"
echo "ok: Activate did not end the application"

# ksni's menu takes (id, event, data, timestamp).
click() {
    gdbus call --session --dest "$ITEM" --object-path /MenuBar \
        --method "$MENU.Event" "$1" clicked "<int32 0>" 0
}

click "$OPEN" > /dev/null || fail "the Open event was rejected"
sleep 1
kill -0 "$APP_PID" 2> /dev/null || fail "the application exited on Open"
echo "ok: Open did not end the application"

# The application exits before it can answer, so the call itself may report
# that; what matters is the exit below.
click "$QUIT" > /dev/null 2>&1
for _ in $(seq 1 50); do
    kill -0 "$APP_PID" 2> /dev/null || break
    sleep 0.1
done
kill -0 "$APP_PID" 2> /dev/null && fail "the application ignored Quit"

wait "$APP_PID"
STATUS=$?
rm -rf "$TMPDIR"
trap - EXIT
[[ "$STATUS" == 0 ]] || fail "Quit exited with $STATUS, expected 0"
echo "ok: Quit exited with 0"
echo "tray-check: PASS"
