#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# Checks the system tray icon over D-Bus, without a display.
#
#   scripts/tray-check.sh
#
# Starts the application on Qt's offscreen platform, waits for its
# StatusNotifierItem to be registered and reads back the properties and the
# menu a tray host would read, twice:
#
# - With the click action at its default, where a click on the icon opens the
#   window. The menu has no "Dashboard" entry then, since it would say the
#   same thing twice. The icon is activated, a menu entry is clicked (the
#   application must keep running both times) and "Exit" is clicked (it must
#   exit with 0).
# - With the click action set to toggle the system proxy, where the click does
#   not open the window. The menu has the "Dashboard" entry, which is clicked
#   (the application must keep running), and "Exit" again. The icon is not
#   activated in this run: that would switch the system proxy of this machine.
#
# Both runs look for the outbound modes: radio buttons in the main menu, with
# the current mode on and no "Outbound Modes" submenu around them. They are
# not clicked, since that would ask a core to change its mode.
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
INTERFACE=org.kde.StatusNotifierItem
MENU=com.canonical.dbusmenu
SCENARIO=""
APP_PID=""
APP_DIR=""
ITEM=""
DIRS=()

cleanup() {
    if [[ -n "$APP_PID" ]]; then
        kill "$APP_PID" 2> /dev/null
        wait "$APP_PID" 2> /dev/null
    fi
    for dir in "${DIRS[@]}"; do
        rm -rf "$dir"
    done
}
trap cleanup EXIT

fail() {
    echo "tray-check: FAIL ($SCENARIO): $*" >&2
    # The application logs to stdout, which is kept in its directory.
    if [[ -n "$APP_DIR" && -f "$APP_DIR/app.log" ]]; then
        tail -n 5 "$APP_DIR/app.log" >&2
    fi
    exit 1
}

# Starts the application on a directory prepared for the scenario, and waits
# for its tray item.
start_app() {
    SCENARIO=$1
    APP_DIR=$2
    "$BIN" --data-dir "$APP_DIR" --no-core > "$APP_DIR/app.log" 2>&1 &
    APP_PID=$!
    ITEM="org.kde.StatusNotifierItem-${APP_PID}-1"
    for _ in $(seq 1 100); do
        busctl --user list --no-pager 2> /dev/null | grep -q "^$ITEM " && break
        kill -0 "$APP_PID" 2> /dev/null || fail "the application exited early"
        sleep 0.1
    done
    busctl --user list --no-pager 2> /dev/null | grep -q "^$ITEM " || {
        echo "tray-check: FAIL ($SCENARIO): $ITEM never registered" >&2
        exit 2
    }
    echo "registered: $ITEM"
}

property() {
    busctl --user get-property "$ITEM" /StatusNotifierItem "$INTERFACE" "$1" 2>&1
}

expect_property() {
    local name=$1 expected=$2 actual
    actual=$(property "$name")
    [[ "$actual" == *"$expected"* ]] || fail "$name is $actual, expected it to contain $expected"
    echo "ok: $name contains $expected"
}

expect_icon() {
    # Two images: 22x22 and 44x44, four bytes per pixel.
    local icon
    icon=$(property IconPixmap)
    [[ "$icon" == "a(iiay) 2 22 22 1936 "* || "$icon" == *"44 44 7744"* ]] ||
        fail "IconPixmap does not carry the 22x22 and 44x44 images: ${icon:0:60}"
    echo "ok: IconPixmap carries a 22x22 and a 44x44 image"
}

layout() {
    busctl --user call --json=short "$ITEM" /MenuBar "$MENU" GetLayout -- iias 0 -1 0
}

# The id of the one menu entry with a label; fails unless there is exactly one.
menu_id() {
    layout | scripts/tray-menu.py "$1"
}

# ksni's menu takes (id, event, data, timestamp).
click() {
    gdbus call --session --dest "$ITEM" --object-path /MenuBar \
        --method "$MENU.Event" "$1" clicked "<int32 0>" 0
}

# True when the application is still running a second later.
alive() {
    sleep 1
    kill -0 "$APP_PID" 2> /dev/null
}

# An outbound mode as a radio button in the main menu, on or off.
expect_mode() {
    layout | scripts/tray-menu.py |
        grep -qE "^  id=[0-9]+ type=radio state=$2 label='$1' enabled=True$" ||
        fail "$1 is not a radio button in the main menu that is $2"
}

# The outbound modes are one choice of three: radio buttons in the main menu,
# the current one on, and no "Outbound Modes" submenu around them any more.
expect_outbound_modes() {
    if layout | scripts/tray-menu.py | grep -q "label='Outbound Modes"; then
        fail "an Outbound Modes entry: the modes have left that submenu"
    fi
    expect_mode "Rule Mode" on
    expect_mode "Global Mode" off
    expect_mode "Direct Mode" off
    echo "ok: Rule Mode, Global Mode and Direct Mode are radio buttons in the main menu, Rule Mode on"
}

# "Exit" must end the application with 0. The application exits before it can
# answer, so the call itself may report that; what matters is the exit.
expect_exit() {
    local status
    click "$(menu_id "Exit")" > /dev/null 2>&1
    for _ in $(seq 1 50); do
        kill -0 "$APP_PID" 2> /dev/null || break
        sleep 0.1
    done
    kill -0 "$APP_PID" 2> /dev/null && fail "the application ignored Exit"
    wait "$APP_PID"
    status=$?
    [[ "$status" == 0 ]] || fail "Exit exited with $status, expected 0"
    echo "ok: Exit exited with 0"
}

# ---- A click on the icon opens the window (the default): no entry for it ----

FIRST=$(mktemp -d)
DIRS+=("$FIRST")
start_app "click opens the window" "$FIRST"

expect_property Id "io.github.handewo.clash-kde.tray"
expect_property Title "Clash KDE"
expect_property Status "Active"
expect_property Menu "/MenuBar"
expect_icon
expect_outbound_modes

layout | scripts/tray-menu.py > /dev/null || fail "could not read the menu layout"
for label in "System Proxy" "TUN Mode" "Exit"; do
    menu_id "$label" > /dev/null || fail "no $label item"
done
if menu_id "Dashboard" > /dev/null 2>&1; then
    fail "a Dashboard item although a click on the icon opens the window"
fi
echo "ok: no Dashboard item while a click on the icon opens the window"

busctl --user call "$ITEM" /StatusNotifierItem "$INTERFACE" Activate -- ii 0 0 > /dev/null ||
    fail "Activate was rejected"
alive || fail "the application exited on Activate"
echo "ok: Activate did not end the application"

# The entry of a submenu does nothing when it is chosen, which makes it a
# harmless one to click.
click "$(menu_id "Open Directory")" > /dev/null || fail "the click on a menu entry was rejected"
alive || fail "the application exited on a click on a menu entry"
echo "ok: a click on a menu entry did not end the application"

expect_exit

# ---- The click toggles the system proxy instead: the window needs its entry ----

SCENARIO="click toggles the system proxy"
SECOND=$(mktemp -d)
DIRS+=("$SECOND")
# The settings as the first run left them, with the click action changed.
cp -r "$FIRST/data" "$SECOND/"
VERGE=$(echo "$SECOND"/data/*/verge.yaml)
[[ -f "$VERGE" ]] || fail "no settings file was found under $SECOND/data"
if grep -q '^tray_event:' "$VERGE"; then
    sed -i 's/^tray_event:.*/tray_event: system_proxy/' "$VERGE"
else
    printf '\ntray_event: system_proxy\n' >> "$VERGE"
fi

start_app "$SCENARIO" "$SECOND"
DASHBOARD=$(menu_id "Dashboard") || fail "no Dashboard item although the click does not open the window"
echo "ok: a Dashboard item while the click does not open the window"
expect_outbound_modes

click "$DASHBOARD" > /dev/null || fail "the Dashboard click was rejected"
alive || fail "the application exited on Dashboard"
echo "ok: Dashboard did not end the application"

expect_exit

rm -rf "${DIRS[@]}"
trap - EXIT
echo "tray-check: PASS"
