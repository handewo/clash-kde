#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# Packages a release build of clash-kde into an .rpm under build/pkg/, for
# Fedora and the other systems that name their packages as Fedora does.
#
#   packaging/rpm/build-rpm.sh
#
# Needs rpmbuild: the package rpm on Debian and Ubuntu, rpm-build on Fedora and
# on openSUSE. The package is for the kind of machine it is built on: an x86-64
# machine makes an x86-64 package, an arm64 machine an arm64 one.

set -euo pipefail

cd "$(dirname "$0")/../.."

VERSION="$(awk -F'"' '/^version =/{print $2; exit}' Cargo.toml)"
if [ ! -x target/release/clash-kde ] || [ ! -x target/release/clash-kde-ctl ]; then
    echo "build-rpm.sh: build target/release/clash-kde and clash-kde-ctl first" >&2
    exit 1
fi
if ! command -v rpmbuild > /dev/null; then
    echo "build-rpm.sh: rpmbuild is not installed (the package rpm, or rpm-build)" >&2
    exit 1
fi
ARCH="$(rpmbuild --eval '%{_arch}' | tr --delete ' \n')"

TOP="$(mktemp -d)"
trap 'rm -rf "$TOP"' EXIT
mkdir -p "$TOP/BUILDROOT" "$TOP/RPMS" "$TOP/SOURCES" "$TOP/SPECS" "$TOP/SRPMS" "$TOP/tmp"

# The spec takes the version from the copy made here, and works in the checkout
# that clash_kde_srcdir names (rpm 4.20 and later would run it in an empty
# directory of its own otherwise).
sed "s/^Version: .*/Version:        ${VERSION}/" packaging/rpm/clash-kde.spec > "$TOP/SPECS/clash-kde.spec"

# --nodeps: the release build is there already, so rpmbuild need not look for
# the build requirements in the database of installed packages. No debuginfo
# package: this is one package to copy to another machine, not a distribution
# build. The scripts rpmbuild writes go under the build's own temporary
# directory, not into /var/tmp, where there may be nothing to write.
rpmbuild -bb --nodeps --define "debug_package %{nil}" \
    --define "_topdir $TOP" \
    --define "_tmppath $TOP/tmp" \
    --define "clash_kde_srcdir $PWD" \
    "$TOP/SPECS/clash-kde.spec"

mkdir -p build/pkg
mv "$TOP/RPMS/$ARCH"/clash-kde-*.rpm build/pkg/
for package in build/pkg/clash-kde-*.rpm; do
    echo "Built $package"
done
