#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# Runs every check that works without a display, in roughly the order that
# fails fastest first.
#
#   scripts/check.sh [--quick]
#
# --quick skips the headless UI runs (smoke, tray, notifications) and only
# formats, lints and tests. The exit code is 1 if any check failed.

set -uo pipefail

cd "$(dirname "$0")/.."

QUICK=false
for argument in "$@"; do
    case "$argument" in
        --quick) QUICK=true ;;
        -h | --help)
            sed -n '4,14p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "check.sh: unknown option $argument" >&2
            exit 2
            ;;
    esac
done

export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/run/user/$(id -u)/bus}"

FAILED=()

run() {
    local name=$1
    shift
    echo
    echo "=== $name ==="
    if "$@"; then
        echo "--- $name: ok"
    else
        echo "--- $name: FAILED"
        FAILED+=("$name")
    fi
}

# The C++ compiler and Qt's code generators are chatty on stderr; keep their
# output only when the step fails.
quiet() {
    local log
    log="$(mktemp)"
    if "$@" > "$log" 2>&1; then
        grep -E "^(warning|error)|Finished|test result:" "$log" || true
        rm --force "$log"
        return 0
    fi
    grep -v -E "^(  cargo::|  [A-Z_]+ = None|cargo:warning=.*(qobject\.h|In file included|  116 \||      \|))" "$log" | tail -60
    rm --force "$log"
    return 1
}

run "format" cargo fmt --all -- --check
run "pins" scripts/check-pins.sh
run "clippy" quiet cargo clippy --workspace --all-targets -- -D warnings
run "tests" quiet cargo test --workspace --locked
run "build" quiet cargo build --bins

QML_FILES="$(find qml -name '*.qml' | sort)"
run "i18n" python3 scripts/i18n-check.py
run "qmllint" quiet /usr/lib/qt6/bin/qmllint \
    -I /usr/lib/x86_64-linux-gnu/qt6/qml -I target/cxxqt/qml_modules $QML_FILES

run "packaging" bash -c '
    set -euo pipefail
    desktop-file-validate packaging/linux/io.github.handewo.clash-kde.desktop
    appstreamcli validate --no-net packaging/linux/io.github.handewo.clash-kde.metainfo.xml
    xmllint --noout packaging/polkit/io.github.handewo.clash-kde.service.policy
    python3 -m json.tool packaging/plasmoid/io.github.handewo.clash_kde.applet/metadata.json > /dev/null
    /usr/lib/qt6/bin/qmllint -I /usr/lib/x86_64-linux-gnu/qt6/qml \
        packaging/plasmoid/io.github.handewo.clash_kde.applet/contents/ui/main.qml
'

if ! $QUICK; then
    if [[ " ${FAILED[*]} " == *" build "* ]]; then
        echo "check.sh: skipping runtime checks because build failed" >&2
    else
        run "smoke" scripts/smoke.sh build/smoke
        run "tray" scripts/tray-check.sh
        run "dbus" scripts/dbus-check.sh
        run "notify" python3 scripts/notify-check.py
    fi
fi

echo
if (( ${#FAILED[@]} )); then
    echo "check: ${#FAILED[@]} failed: ${FAILED[*]}"
    exit 1
fi
echo "check: all passed"
