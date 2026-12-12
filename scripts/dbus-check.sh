#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# End-to-end check of the session D-Bus control API (`io.github.handewo.clash_kde`)
# and the `clash-kde-ctl` CLI against an isolated mock-mihomo instance.
#
#   scripts/dbus-check.sh

set -euo pipefail

cd "$(dirname "$0")/.."

export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}"
export QT_QPA_PLATFORM=offscreen

APP=./target/debug/clash-kde
CTL=./target/debug/clash-kde-ctl
TMPDIR=$(mktemp -d)

"$APP" --data-dir "$TMPDIR" --mock-mihomo 2> /tmp/clash-kde-dbus-check.stderr &
APP_PID=$!

cleanup() {
    kill "$APP_PID" 2> /dev/null || true
    wait "$APP_PID" 2> /dev/null || true
    rm -rf "$TMPDIR"
}
trap cleanup EXIT

for _ in $(seq 1 100); do
    if busctl --user list --no-pager 2> /dev/null | grep -q "^io\.github\.handewo\.clash_kde "; then
        break
    fi
    kill -0 "$APP_PID" 2> /dev/null || { echo "dbus-check: FAIL: app exited early" >&2; exit 1; }
    sleep 0.1
done

busctl --user list --no-pager 2> /dev/null | grep -q "^io\.github\.handewo\.clash_kde " || {
    echo "dbus-check: FAIL: io.github.handewo.clash_kde never registered on D-Bus" >&2
    exit 2
}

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

"$CTL" quit
for _ in $(seq 1 50); do
    kill -0 "$APP_PID" 2> /dev/null || break
    sleep 0.1
done
kill -0 "$APP_PID" 2> /dev/null && { echo "dbus-check: FAIL: app ignored quit" >&2; exit 1; }
wait "$APP_PID"
trap - EXIT
rm -rf "$TMPDIR"
echo "dbus-check: PASS"
