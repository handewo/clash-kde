#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# End-to-end check of the session D-Bus control API (`io.github.handewo.clash_kde`)
# and the `clash-kde-ctl` CLI against an isolated mock-mihomo instance.
#
#   scripts/dbus-check.sh
#
# Runs on a session bus of its own (dbus-run-session with
# dbus-check-session.conf). An instance that is running in the session keeps its
# own name and tray entry, which matters here because the check starts a second
# application instance next to the one under test.
#
# Exit code: 0 pass, 1 a check failed, 2 the control name never registered.

set -euo pipefail

SELF="$(readlink -f "$0")"
cd "$(dirname "$SELF")/.."

if [[ -z "${CLASH_KDE_CHECK_PRIVATE_BUS:-}" ]]; then
    if ! command -v dbus-run-session > /dev/null; then
        echo "dbus-check: FAIL: dbus-run-session is needed to run on a private session bus" >&2
        exit 1
    fi
    export CLASH_KDE_CHECK_PRIVATE_BUS=1
    exec dbus-run-session --config-file=scripts/dbus-check-session.conf -- "$SELF" "$@"
fi

export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}"
export QT_QPA_PLATFORM=offscreen

APP=./target/debug/clash-kde
CTL=./target/debug/clash-kde-ctl
NAME=io.github.handewo.clash_kde
# Every temporary directory of the check, removed by `cleanup` on every way out.
TEMP_DIRS=()
TMPDIR=$(mktemp -d)
TEMP_DIRS+=("$TMPDIR")
LOGDIR=$(mktemp -d)
TEMP_DIRS+=("$LOGDIR")
SECOND_PID=""

"$APP" --data-dir "$TMPDIR" --mock-mihomo 2> /tmp/clash-kde-dbus-check.stderr &
APP_PID=$!

cleanup() {
    kill "$APP_PID" ${SECOND_PID:+"$SECOND_PID"} 2> /dev/null || true
    wait "$APP_PID" ${SECOND_PID:+"$SECOND_PID"} 2> /dev/null || true
    rm -rf -- "${TEMP_DIRS[@]}"
}
trap cleanup EXIT

fail() {
    echo "dbus-check: FAIL: $*" >&2
    exit 1
}

# The PID that owns the control name, if any.
name_owner() {
    busctl --user list --no-pager 2> /dev/null | awk -v name="$NAME" '$1 == name { print $2 }'
}

for _ in $(seq 1 100); do
    if [[ -n "$(name_owner)" ]]; then
        break
    fi
    kill -0 "$APP_PID" 2> /dev/null || fail "app exited early"
    sleep 0.1
done
[[ -n "$(name_owner)" ]] || {
    echo "dbus-check: FAIL: $NAME never registered on D-Bus" >&2
    exit 2
}
[[ "$(name_owner)" == "$APP_PID" ]] || fail "$NAME is owned by PID $(name_owner), not by the app under test"

STATUS="$("$CTL" status --json)"
python3 - "$STATUS" <<'EOF'
import json, sys
s = json.loads(sys.argv[1])
assert s["runningMode"] == "Sidecar", f"expected Sidecar, got {s}"
assert s["coreVersion"] == "v1.19.34-mock", f"unexpected version: {s}"
print(f"ok: status reported mode={s['mode']} core={s['coreVersion']}")
EOF

"$CTL" mode global
STATUS2="$("$CTL" status --json)"
python3 - "$STATUS2" <<'EOF'
import json, sys
s = json.loads(sys.argv[1])
assert s["mode"] == "global", f"expected mode=global after set_mode, got {s}"
print("ok: mode switched to global via clash-kde-ctl")
EOF

"$CTL" select Proxy "Frankfurt 01"
GROUPS_JSON="$("$CTL" groups --json)"
python3 - "$GROUPS_JSON" <<'EOF'
import json, sys
groups = json.loads(sys.argv[1])
proxy = next((g for g in groups if g["name"] == "Proxy"), None)
assert proxy is not None and proxy["now"] == "Frankfurt 01", f"expected Proxy.now=Frankfurt 01, got {proxy}"
print("ok: Proxy switched to Frankfurt 01 via clash-kde-ctl")
EOF

# A second instance has to leave the name to the instance that holds it. It
# used to take the name over, which moved the CLI and the plasmoid to the
# newcomer and left the first instance without a control interface for good.
# (The application logs to stdout.)
SECOND_DIR=$(mktemp -d)
TEMP_DIRS+=("$SECOND_DIR")
"$APP" --data-dir "$SECOND_DIR" --no-core > "$LOGDIR/second-instance.log" 2>&1 &
SECOND_PID=$!
for _ in $(seq 1 100); do
    if grep -q "is owned by another instance" "$LOGDIR/second-instance.log"; then
        break
    fi
    kill -0 "$SECOND_PID" 2> /dev/null || fail "the second instance exited early"
    sleep 0.1
done
grep -q "D-Bus control interface registered" "$LOGDIR/second-instance.log" &&
    fail "the second instance took $NAME over"
grep -q "is owned by another instance" "$LOGDIR/second-instance.log" ||
    fail "the second instance neither took nor declined $NAME. Its log ends with: $(tail -c 400 "$LOGDIR/second-instance.log")"
[[ "$(name_owner)" == "$APP_PID" ]] ||
    fail "$NAME is owned by PID $(name_owner) while the app under test is $APP_PID"

kill "$SECOND_PID"
wait "$SECOND_PID" 2> /dev/null || true
SECOND_PID=""
[[ "$(name_owner)" == "$APP_PID" ]] || fail "$NAME lost after the second instance left"
echo "ok: a second instance left the control name to the running one"

# The instance under test must still answer.
[[ "$("$CTL" status --json | python3 -c 'import json, sys; print(json.load(sys.stdin)["mode"])')" == "global" ]] ||
    fail "the app under test no longer answers after a second instance started"

"$CTL" quit
for _ in $(seq 1 50); do
    kill -0 "$APP_PID" 2> /dev/null || break
    sleep 0.1
done
kill -0 "$APP_PID" 2> /dev/null && fail "app ignored quit"
wait "$APP_PID"
rm -rf -- "${TEMP_DIRS[@]}"
trap - EXIT
echo "dbus-check: PASS"
