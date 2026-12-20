#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# Downloads what the application expects to find next to itself: the mihomo
# cores, the privileged-service binaries and the geodata.
#
#   scripts/fetch-runtime.sh [--force] [--target x86_64|aarch64|armv7]
#
# Everything lands in runtime/ (not part of the repository) and is linked next
# to the executables in target/debug and target/release. Re-running only
# repairs the links; --force downloads again.
#
# Versions can be pinned through the environment: MIHOMO_VERSION (v1.19.34),
# MIHOMO_ALPHA_VERSION (alpha-8fd7667) and SERVICE_VERSION. The service version
# must match the revision of the clash_verge_service_ipc crate the backend is
# pinned to: the two speak one protocol.

set -euo pipefail

cd "$(dirname "$0")/.."

TARGET="$(uname -m)"
FORCE=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --force) FORCE=true ;;
        --target)
            [[ $# -ge 2 ]] || {
                echo "fetch-runtime: --target needs a value" >&2
                exit 2
            }
            TARGET="$2"
            shift
            ;;
        -h | --help)
            sed -n '4,18p' "$0" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "fetch-runtime: unknown argument $1" >&2
            exit 2
            ;;
    esac
    shift
done

case "$TARGET" in
    x86_64) MIHOMO_ARCH="amd64-v2"; SERVICE_TRIPLE="x86_64-unknown-linux-gnu" ;;
    aarch64) MIHOMO_ARCH="arm64"; SERVICE_TRIPLE="aarch64-unknown-linux-gnu" ;;
    armv7) MIHOMO_ARCH="armv7"; SERVICE_TRIPLE="armv7-unknown-linux-gnueabihf" ;;
    *)
        echo "fetch-runtime: no build for $TARGET" >&2
        exit 2
        ;;
esac

MIHOMO_RELEASES="https://github.com/MetaCubeX/mihomo/releases"
SERVICE_VERSION="${SERVICE_VERSION:-2.8.2}"
SERVICE_RELEASE="https://github.com/clash-verge-rev/clash-verge-service-ipc/releases/download/v${SERVICE_VERSION}"
GEO_RELEASE="https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest"

BIN="runtime/bin"
RESOURCES="runtime/resources"
STAMP="runtime/VERSIONS"
SERVICE_BINARIES=(clash-verge-service clash-verge-service-install clash-verge-service-uninstall)
LINKS=(verge-mihomo verge-mihomo-alpha "${SERVICE_BINARIES[@]}")

say() {
    echo "fetch-runtime: $*"
}

# Downloads a URL to a file, leaving nothing behind on failure.
fetch() {
    curl --silent --show-error --fail --location --retry 3 --output "$2" "$1" ||
        {
            rm --force "$2"
            say "could not download $1"
            exit 1
        }
}

text_of() {
    curl --silent --show-error --fail --location --retry 3 "$1" | tr --delete '[:space:]'
}

download_cores() {
    local -a names=(verge-mihomo verge-mihomo-alpha)
    local -a versions=("$1" "$2")
    local -a prefixes=("$MIHOMO_RELEASES/download/$1" "$MIHOMO_RELEASES/download/Prerelease-Alpha")
    local index name version asset archive magic
    for index in 0 1; do
        name="${names[index]}"
        version="${versions[index]}"
        asset="mihomo-linux-${MIHOMO_ARCH}-${version}.gz"
        [[ -e "$BIN/$name" ]] && continue
        archive="$(mktemp)"
        fetch "${prefixes[index]}/$asset" "$archive"
        # A gzip file starts with 1f 8b; anything else is an error page.
        magic="$(od --address-radix=n --format=x1 --read-bytes=2 "$archive" | tr --delete ' \n')"
        if [[ "$magic" != 1f8b ]]; then
            rm --force "$archive"
            say "$asset is not a gzip file"
            exit 1
        fi
        gunzip --stdout "$archive" > "$BIN/$name"
        rm --force "$archive"
        chmod 755 "$BIN/$name"
        echo "$name=$version"
    done
}

download_service() {
    local archive_name="clash-verge-service-ipc-v${SERVICE_VERSION}-${SERVICE_TRIPLE}.tar.gz"
    local binary unpack found entry
    for binary in "${SERVICE_BINARIES[@]}"; do
        [[ -e "$BIN/$binary" ]] && return
    done
    unpack="$(mktemp --directory)"
    fetch "$SERVICE_RELEASE/$archive_name" "$unpack/$archive_name"
    fetch "$SERVICE_RELEASE/SHA256SUMS" "$unpack/SHA256SUMS"
    if ! (
        cd "$unpack"
        grep --fixed-strings " $archive_name" SHA256SUMS | sha256sum --check --strict --status -
    ); then
        rm --recursive --force "$unpack"
        say "$archive_name does not match its SHA256SUMS"
        exit 1
    fi
    # No member may reach outside the directory it is unpacked into.
    while read -r entry; do
        if [[ "$entry" = /* || "/$entry" == */../* || "$entry" == */.. ]]; then
            rm --recursive --force "$unpack"
            say "$archive_name has an unsafe member: $entry"
            exit 1
        fi
    done < <(tar --list --gzip --file "$unpack/$archive_name")
    tar --extract --gzip --file "$unpack/$archive_name" --directory "$unpack" --no-same-owner
    for binary in "${SERVICE_BINARIES[@]}"; do
        found="$(find "$unpack" -type f -name "$binary" -print -quit)"
        if [[ -z "$found" ]]; then
            rm --recursive --force "$unpack"
            say "$binary is not in $archive_name"
            exit 1
        fi
        cp "$found" "$BIN/$binary"
        chmod 755 "$BIN/$binary"
    done
    rm --recursive --force "$unpack"
    echo "clash-verge-service=$SERVICE_VERSION"
}

download_geodata() {
    local pairs=("Country.mmdb=country.mmdb" "ASN.mmdb=GeoLite2-ASN.mmdb" "geoip.dat=geoip.dat" "geosite.dat=geosite.dat")
    local pair name asset
    for pair in "${pairs[@]}"; do
        name="${pair%%=*}"
        asset="${pair##*=}"
        [[ -e "$RESOURCES/$name" ]] && continue
        fetch "$GEO_RELEASE/$asset" "$RESOURCES/$name"
    done
    echo "geodata=latest"
}

if [[ -f "$STAMP" && "$FORCE" == false ]]; then
    say "already fetched, use --force to download again:"
    sed 's/^/  /' "$STAMP"
else
    rm --recursive --force "$BIN" "$RESOURCES"
    mkdir --parents "$BIN" "$RESOURCES"
    MIHOMO_VERSION="${MIHOMO_VERSION:-$(text_of "$MIHOMO_RELEASES/latest/download/version.txt")}"
    MIHOMO_ALPHA_VERSION="${MIHOMO_ALPHA_VERSION:-$(text_of "$MIHOMO_RELEASES/download/Prerelease-Alpha/version.txt")}"
    say "mihomo $MIHOMO_VERSION, mihomo $MIHOMO_ALPHA_VERSION, service $SERVICE_VERSION"
    # The stamp is put in place only once everything succeeded, so an
    # interrupted run starts over instead of passing for a complete one.
    stamp="$(mktemp)"
    {
        download_cores "$MIHOMO_VERSION" "$MIHOMO_ALPHA_VERSION"
        download_service
        download_geodata
    } > "$stamp"
    mv "$stamp" "$STAMP"
fi

# Links beside the executables. Absolute, so they work from any directory;
# replaced, so a moved checkout is repaired. Both build directories are made
# here, so that a first build finds the links. Started without any, the
# application makes an empty `resources` directory next to itself: an empty
# one is taken away here, one with files in it is left alone.
ROOT="$(pwd)"
for profile in debug release; do
    directory="target/$profile"
    mkdir --parents "$directory"
    if [[ -d "$directory/resources" && ! -L "$directory/resources" ]] && rmdir "$directory/resources" 2> /dev/null; then
        say "took away the empty $directory/resources"
    fi
    for name in "${LINKS[@]}"; do
        ln --symbolic --force --no-dereference "$ROOT/$BIN/$name" "$directory/$name"
    done
    if [[ -d "$directory/resources" && ! -L "$directory/resources" ]]; then
        # A directory with files in it is a place the application looks, so it stays.
        say "$directory/resources holds files: the geodata is not linked there"
        continue
    fi
    ln --symbolic --force --no-target-directory "$ROOT/$RESOURCES" "$directory/resources"
    say "linked into $directory"
done

"$BIN/verge-mihomo" -v
