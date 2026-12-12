#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# Verifies that every git dependency and pinned cxx-qt/cxx crate in Cargo.lock
# matches the expected revision, and that no unpinned git dependency crept in.
#
#   scripts/check-pins.sh

set -euo pipefail

cd "$(dirname "$0")/.."

python3 - <<'EOF'
import json
import subprocess
import sys

EXPECTED_GIT = {
    "https://github.com/clash-verge-rev/clash-verge-rev.git": "8e1889fc70d35b142eb3db3be2d2158789c061fa",
    "https://github.com/clash-verge-rev/clash-verge-service-ipc.git": "3e06ff153e9cb19ae20e0a61f861b371d3f7b2aa",
    "https://github.com/clash-verge-rev/sysproxy-rs.git": "2c9d0a538052aac6e44ad413156a6e848da262b9",
    "https://github.com/Tunglies/tristr": "d849e5cff47a570849c2e1bada0a2b6481cf3378",
    # Transitive from clash-verge-logging; Cargo.lock pins it.
    "https://github.com/Tunglies/tracing-estuary.git": "14c3a1e98a21f19b70a92cbe9a7a731cdfea612d",
}

EXPECTED_CXX_QT = {
    "cxx-qt": "0.10.0",
    "cxx-qt-lib": "0.10.0",
    "cxx-qt-build": "0.10.0",
}

raw = subprocess.check_output(["cargo", "metadata", "--format-version", "1", "--locked"])
meta = json.loads(raw)

failures = []
seen_repos = set()
cxx_versions = []
cxx_qt_versions = {}

for pkg in meta["packages"]:
    name = pkg["name"]
    version = pkg["version"]
    source = pkg.get("source") or ""

    if source.startswith("git+"):
        body = source[len("git+"):]
        url_part, _, rev = body.partition("#")
        repo = url_part.split("?", 1)[0]
        seen_repos.add(repo)
        expected = EXPECTED_GIT.get(repo)
        if expected is None:
            failures.append(f"unexpected git dependency {name} from {repo}#{rev}")
        elif rev != expected:
            failures.append(f"{name} ({repo}) is at {rev}, expected {expected}")

    if name in EXPECTED_CXX_QT:
        cxx_qt_versions.setdefault(name, []).append(version)
    if name == "cxx":
        cxx_versions.append(version)

for repo in EXPECTED_GIT:
    if repo not in seen_repos:
        failures.append(f"expected git dependency repo {repo} not found in graph")

for name, expected in EXPECTED_CXX_QT.items():
    found = cxx_qt_versions.get(name, [])
    if found != [expected]:
        failures.append(f"{name} versions {found}, expected [{expected!r}]")

if len(cxx_versions) != 1:
    failures.append(f"expected exactly one copy of cxx in graph, found {cxx_versions}")

if failures:
    for failure in failures:
        print(f"check-pins: FAIL: {failure}", file=sys.stderr)
    sys.exit(1)

print(
    f"check-pins: ok ({len(seen_repos)} git repos pinned, "
    f"cxx-qt 0.10.0, single cxx {cxx_versions[0]})"
)
EOF
