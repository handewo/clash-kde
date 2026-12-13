# SPDX-FileCopyrightText: 2026 clash-kde contributors
# SPDX-License-Identifier: GPL-3.0-only

Name:           clash-kde
Version:        0.1.0
Release:        1%{?dist}
Summary:        Native KDE Plasma 6 proxy client powered by Mihomo
License:        GPL-3.0-only
URL:            https://github.com/handewo/clash-kde
# Conflicts with clash-verge because both share clash-verge-service and the
# system-wide single-core execution lock (/tmp/clash-verge-service.core-execution.lock).
Conflicts:      clash-verge

BuildRequires:  cargo
BuildRequires:  cmake
BuildRequires:  pkgconf-pkg-config
BuildRequires:  qt6-qtbase-devel
BuildRequires:  qt6-qtdeclarative-devel
BuildRequires:  kf6-kirigami-devel
BuildRequires:  kf6-kirigami-addons-devel

Requires:       qt6-qtwayland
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
scripts/fetch-runtime.sh
cargo build --release --locked --bins

%install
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
install -Dm644 packaging/polkit/io.github.handewo.clash-kde.service.policy \
    %{buildroot}%{_datadir}/polkit-1/actions/io.github.handewo.clash-kde.service.policy

for icon in assets/icons/clash-kde-*.png; do
    size="$(basename "$icon" .png)"
    size="${size##*-}"
    install -Dm644 "$icon" "%{buildroot}%{_datadir}/icons/hicolor/${size}x${size}/apps/io.github.handewo.clash-kde.png"
done
install -Dm644 assets/icons/clash-kde.svg \
    "%{buildroot}%{_datadir}/icons/hicolor/scalable/apps/io.github.handewo.clash-kde.svg"

install -dm755 %{buildroot}%{_datadir}/plasma/plasmoids
cp -r packaging/plasmoid/io.github.handewo.clash_kde.applet %{buildroot}%{_datadir}/plasma/plasmoids/

%files
%license LICENSE NOTICE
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
