// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Global toolbar replacing Clash Verge Rev's Home dashboard cards:
 * active profile selector + update, outbound mode switcher (Rule / Global /
 * Direct), network tools button, system proxy toggle with observed-state
 * indicator, and live TUN toggle (routes to Privileged Service setup when not
 * yet capable).
 */
QQC2.ToolBar {
    id: toolbar

    signal openTools()

    contentItem: RowLayout {
        spacing: Kirigami.Units.smallSpacing

        // ---- Profile selector ----
        // Takes the space left over at the narrowest window size, where the
        // rest of the toolbar needs every pixel, and shows more of a long
        // profile name on a wide one.
        QQC2.ComboBox {
            id: profileBox
            Layout.fillWidth: true
            Layout.minimumWidth: 120
            Layout.preferredWidth: 190
            Layout.maximumWidth: 240
            model: ProfilesStore.selectableItems
            textRole: "name"
            currentIndex: ProfilesStore.currentSelectableIndex
            enabled: !ProfilesStore.busy && ProfilesStore.selectableItems.length > 0
            displayText: ProfilesStore.currentProfile
                ? (ProfilesStore.currentProfile.name || ProfilesStore.currentProfile.uid || I18n.t("kde.toolbar.unnamedProfile"))
                : I18n.t("kde.toolbar.noProfile")
            onActivated: function (index) {
                const item = ProfilesStore.selectableItems[index];
                if (item && item.uid)
                    ProfilesStore.select(String(item.uid));
            }
        }

        QQC2.ToolButton {
            icon.name: "view-refresh"
            enabled: ProfilesStore.currentProfile !== null
                && ProfilesStore.currentProfile.type === "remote"
                && !ProfilesStore.isUpdating(ProfilesStore.current)
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.text: I18n.t("kde.toolbar.updateProfile")
            onClicked: ProfilesStore.updateCurrent()
        }

        QQC2.ToolSeparator {}

        // ---- Outbound mode switcher ----
        RowLayout {
            spacing: 2

            Repeater {
                model: [
                    { "id": "rule", "key": "proxies.page.modes.rule" },
                    { "id": "global", "key": "proxies.page.modes.global" },
                    { "id": "direct", "key": "proxies.page.modes.direct" }
                ]

                delegate: QQC2.ToolButton {
                    required property var modelData
                    text: I18n.t(modelData.key)
                    checkable: true
                    autoExclusive: true
                    checked: ClashStore.mode === modelData.id
                    enabled: !ClashStore.busy
                    onClicked: ClashStore.setMode(modelData.id)
                }
            }
        }

        Item {
            Layout.fillWidth: true
        }

        QQC2.ToolButton {
            visible: !VergeStore.liteMode
            icon.name: "tools"
            QQC2.ToolTip.visible: hovered
            QQC2.ToolTip.text: I18n.t("kde.toolbar.tools")
            onClicked: toolbar.openTools()
        }

        QQC2.ToolSeparator {
            visible: !VergeStore.liteMode
        }

        // ---- System proxy switch + observed indicator ----
        RowLayout {
            spacing: Kirigami.Units.smallSpacing

            Rectangle {
                Layout.preferredWidth: 8
                Layout.preferredHeight: 8
                radius: 4
                color: VergeStore.observedSystemProxyEnabled
                    ? Kirigami.Theme.positiveTextColor
                    : (VergeStore.systemProxyEnabled ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.disabledTextColor)

                QQC2.ToolTip.visible: obsHover.hovered
                QQC2.ToolTip.text: VergeStore.observedSystemProxyEnabled
                    ? I18n.t("kde.toolbar.systemProxyActive", { "server": VergeStore.systemProxy.server || "" })
                    : I18n.t("kde.toolbar.systemProxyOff")

                HoverHandler {
                    id: obsHover
                }
            }

            QQC2.Switch {
                id: sysProxySwitch
                text: I18n.t("kde.toolbar.systemProxy")
                checked: VergeStore.systemProxyEnabled
                enabled: Backend.ready && !VergeStore.busy
                onToggled: VergeStore.setSystemProxy(checked)
            }
        }

        QQC2.ToolSeparator {}

        // ---- TUN switch (opens Privileged Service setup when not capable) ----
        QQC2.Switch {
            id: tunSwitch
            text: I18n.t("kde.toolbar.tun")
            checked: VergeStore.tunEnabled
            enabled: Backend.ready && !VergeStore.busy
            QQC2.ToolTip.visible: hovered && !RunState.tunCapable
            QQC2.ToolTip.text: I18n.t("kde.toolbar.tunUnavailable")
            onToggled: VergeStore.setTunMode(checked)
        }
    }
}
