# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only

# For Fedora and the other systems that name their packages as Fedora does.
# `packaging/rpm/build-rpm.sh` builds it from a checkout, and the version
# comes from Cargo.toml in place of the one below.

# Where the checkout is. The build script names it; rpm before 4.20 runs the
# recipe in the directory it is told to build in, which is the checkout then.
%{!?clash_kde_srcdir:%{global clash_kde_srcdir .}}
%global srcdir %{clash_kde_srcdir}
%{!?_licensedir:%global _licensedir %{_datadir}/licenses}

Name:           clash-kde
Version:        0.1.0
Release:        1%{?dist}
Summary:        Native KDE Plasma 6 proxy client powered by Mihomo
License:        GPL-3.0-only
URL:            https://github.com/handewo/clash-kde
# Conflicts with clash-verge because both share clash-verge-service and the
# system-wide single-core execution lock (/tmp/clash-verge-service.core-execution.lock).
Conflicts:      clash-verge
Conflicts:      clash-verge-rev

# Cargo.toml asks for Rust 1.100. Fedora 45 ships 1.98, so the build there
# takes it from rustup; the version here lets rpmbuild say so instead.
BuildRequires:  cargo >= 1.100
BuildRequires:  cmake
BuildRequires:  mold
BuildRequires:  pkgconf-pkg-config
BuildRequires:  qt6-qtbase-devel
BuildRequires:  qt6-qtdeclarative-devel
BuildRequires:  kf6-kirigami-devel
BuildRequires:  kf6-kirigami-addons-devel
# The theme setting keeps the colours of a chosen scheme with the application's
# own settings, through KDE Frameworks' configuration library.
BuildRequires:  kf6-kconfig-devel

# Everything the application needs at run time: one minor version of Qt, the
# one on the machine the package is built on (the QML files are compiled
# ahead of time into the binary, and a binary made with Qt 6.10 does not
# load with Qt 6.11). So there is one package per minor version of Qt, not
# per release: Fedora 44 and RHEL 10 have Qt 6.10, and the package built on
# RHEL 10 runs on Fedora 44 too. Then the packages that hold the QML modules
# it imports and the plugins without which it cannot open a window or draw an
# icon, the icon theme it names, the certificate roots it reads when it builds
# the client for its core, and KDE's configuration library, which a theme set
# to Light or Dark keeps its colours through, with its configuration tool,
# without which it cannot switch the system proxy.
%global qt_version %(pkg-config --modversion Qt6Core 2> /dev/null || echo 6.10.2)
Requires:       qt6-qtbase >= %(echo %{qt_version} | cut -d. -f1,2)
Requires:       qt6-qtbase < %(echo %{qt_version} | cut -d. -f1,2 | awk -F. '{ print $1 "." ($2 + 1) }')
Requires:       qt6-qtbase-gui
Requires:       qt6-qtdeclarative
Requires:       qt6-qtwayland
Requires:       qt6-qtsvg
Requires:       breeze-icon-theme
Requires:       ca-certificates
Requires:       kf6-kconfig
Requires:       kf6-kirigami
Requires:       kf6-kirigami-addons
Requires:       kf6-kquickcharts
Requires:       kf6-syntax-highlighting
Requires:       kf6-qqc2-desktop-style

%description
Clash KDE is a single-process, native KDE Plasma 6 proxy client combining the
Rust backend ported from Clash Verge Rev with a Kirigami/QML UI via CXX-Qt.
Includes the clash-kde-ctl session D-Bus CLI, KGlobalAccel global shortcuts,
polkit policy for clash-verge-service, and a Plasma 6 panel widget.

%build
cd %{srcdir}
scripts/fetch-runtime.sh
cargo build --release --locked --bins

%install
cd %{srcdir}
install -Dm755 target/release/clash-kde %{buildroot}%{_libdir}/clash-kde/clash-kde
install -Dm755 target/release/clash-kde-ctl %{buildroot}%{_bindir}/clash-kde-ctl
install -dm755 %{buildroot}%{_bindir}
ln -s ../%{_lib}/clash-kde/clash-kde %{buildroot}%{_bindir}/clash-kde

for bin in verge-mihomo verge-mihomo-alpha clash-verge-service clash-verge-service-install clash-verge-service-uninstall; do
    if [ -f "runtime/bin/$bin" ]; then
        install -Dm755 "runtime/bin/$bin" "%{buildroot}%{_libdir}/clash-kde/$bin"
    fi
done
for res in runtime/resources/*; do
    [ -f "$res" ] && install -Dm644 "$res" "%{buildroot}%{_datadir}/clash-kde/$(basename "$res")"
done

install -Dm644 packaging/linux/io.github.handewo.clash-kde.desktop \
    %{buildroot}%{_datadir}/applications/io.github.handewo.clash-kde.desktop
install -Dm644 packaging/linux/io.github.handewo.clash-kde.metainfo.xml \
    %{buildroot}%{_datadir}/metainfo/io.github.handewo.clash-kde.metainfo.xml
# The actions of the policy name the application's folder, which is the library
# directory's: /usr/lib64 on this architecture where the file says /usr/lib.
install -d %{buildroot}%{_datadir}/polkit-1/actions
sed 's#/usr/lib/clash-kde#%{_libdir}/clash-kde#g' packaging/polkit/io.github.handewo.clash-kde.service.policy \
    > %{buildroot}%{_datadir}/polkit-1/actions/io.github.handewo.clash-kde.service.policy
chmod 644 %{buildroot}%{_datadir}/polkit-1/actions/io.github.handewo.clash-kde.service.policy

for icon in assets/icons/clash-kde-*.png; do
    size="$(basename "$icon" .png)"
    size="${size##*-}"
    install -Dm644 "$icon" "%{buildroot}%{_datadir}/icons/hicolor/${size}x${size}/apps/io.github.handewo.clash-kde.png"
done
install -Dm644 assets/icons/clash-kde.svg \
    "%{buildroot}%{_datadir}/icons/hicolor/scalable/apps/io.github.handewo.clash-kde.svg"

install -dm755 %{buildroot}%{_datadir}/plasma/plasmoids
cp -r packaging/plasmoid/io.github.handewo.clash_kde.applet %{buildroot}%{_datadir}/plasma/plasmoids/

install -Dm644 -t "%{buildroot}%{_licensedir}/%{name}" LICENSE NOTICE

%files
%{_licensedir}/%{name}/LICENSE
%{_licensedir}/%{name}/NOTICE
%{_bindir}/clash-kde
%{_bindir}/clash-kde-ctl
%{_libdir}/clash-kde/
%{_datadir}/clash-kde/
%{_datadir}/applications/io.github.handewo.clash-kde.desktop
%{_datadir}/metainfo/io.github.handewo.clash-kde.metainfo.xml
%{_datadir}/polkit-1/actions/io.github.handewo.clash-kde.service.policy
%{_datadir}/icons/hicolor/*/apps/io.github.handewo.clash-kde.png
%{_datadir}/icons/hicolor/scalable/apps/io.github.handewo.clash-kde.svg
%{_datadir}/plasma/plasmoids/io.github.handewo.clash_kde.applet/

%changelog
* Sun Dec 20 2026 clash-kde contributors <noreply@github.com> - 0.1.0-1
- First package.
