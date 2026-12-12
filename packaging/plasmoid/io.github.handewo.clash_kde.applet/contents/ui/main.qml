// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts

import org.kde.kirigami as Kirigami
import org.kde.plasma.components as PlasmaComponents
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.extras as PlasmaExtras
import org.kde.plasma.plasma5support as Plasma5Support
import org.kde.plasma.plasmoid

/**
 * KDE Plasma 6 panel widget for Clash KDE.
 *
 * Talks to a running `clash-kde` instance through `clash-kde-ctl` (which uses
 * the `io.github.handewo.clash_kde` session D-Bus service) so the applet stays pure
 * QML with zero C++ plugin build step.
 */
PlasmoidItem {
    id: root

    property bool running: false
    property string mode: "rule"
    property bool systemProxy: false
    property bool tunEnabled: false
    property string activeProfile: ""
    property real upRate: 0
    property real downRate: 0
    property real memoryBytes: 0
    property var groups: []
    property int selectedGroupIndex: 0

    readonly property bool vertical: Plasmoid.formFactor === PlasmaCore.Types.Vertical

    function formatRate(bytesPerSec: real): string {
        const v = Math.max(0, Number(bytesPerSec || 0));
        if (v < 1024)
            return Math.round(v) + " B/s";
        if (v < 1024 * 1024)
            return (v / 1024).toFixed(1) + " K/s";
        return (v / (1024 * 1024)).toFixed(1) + " M/s";
    }

    function formatBytes(bytes: real): string {
        const v = Math.max(0, Number(bytes || 0));
        if (v < 1024 * 1024)
            return (v / 1024).toFixed(0) + " KiB";
        return (v / (1024 * 1024)).toFixed(1) + " MiB";
    }

    function shellQuote(arg: string): string {
        return "'" + String(arg).replace(/'/g, "'\\''") + "'";
    }

    function runCtl(cmd: string) {
        execSource.connectSource(cmd);
    }

    function pollStatus() {
        runCtl("clash-kde-ctl status --json");
        if (root.expanded)
            runCtl("clash-kde-ctl groups --json");
    }

    onExpandedChanged: {
        if (expanded)
            pollStatus();
    }

    Component.onCompleted: pollStatus()

    Timer {
        interval: 2000
        repeat: true
        running: true
        onTriggered: root.pollStatus()
    }

    Plasma5Support.DataSource {
        id: execSource
        engine: "executable"
        connectedSources: []

        onNewData: function (sourceName, data) {
            const code = data["exit code"];
            const stdout = String(data["stdout"] || "").trim();
            disconnectSource(sourceName);

            if (sourceName === "clash-kde-ctl status --json") {
                if (code !== 0 || stdout.length === 0) {
                    root.running = false;
                    root.upRate = 0;
                    root.downRate = 0;
                    return;
                }
                try {
                    const obj = JSON.parse(stdout);
                    root.running = true;
                    root.mode = String(obj.mode || "rule");
                    root.systemProxy = Boolean(obj.systemProxy);
                    root.tunEnabled = Boolean(obj.tunEnabled);
                    root.activeProfile = String(obj.activeProfile || "");
                    root.upRate = Number(obj.upRate || 0);
                    root.downRate = Number(obj.downRate || 0);
                    root.memoryBytes = Number(obj.memory || 0);
                } catch (_ignored) {
                    root.running = false;
                }
            } else if (sourceName === "clash-kde-ctl groups --json") {
                if (code === 0 && stdout.length > 0) {
                    try {
                        const list = JSON.parse(stdout);
                        if (list && typeof list.length === "number")
                            root.groups = list;
                    } catch (_ignored) {}
                }
            } else if (code === 0) {
                root.pollStatus();
            }
        }
    }

    toolTipMainText: root.running
        ? ("Clash KDE (" + root.mode + ")")
        : "Clash KDE (stopped)"
    toolTipSubText: root.running
        ? ("↑ " + formatRate(root.upRate) + "  ↓ " + formatRate(root.downRate)
            + (root.activeProfile ? ("\n" + root.activeProfile) : ""))
        : "Click to open"

    compactRepresentation: MouseArea {
        Layout.minimumWidth: root.vertical ? Kirigami.Units.iconSizes.smallMedium : compactRow.implicitWidth + 8
        Layout.minimumHeight: Kirigami.Units.iconSizes.smallMedium
        onClicked: root.expanded = !root.expanded

        RowLayout {
            id: compactRow
            anchors.centerIn: parent
            spacing: 4

            Kirigami.Icon {
                Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                source: "io.github.handewo.clash-kde"
            }

            Rectangle {
                Layout.preferredWidth: 7
                Layout.preferredHeight: 7
                radius: 4
                color: !root.running
                    ? Kirigami.Theme.disabledTextColor
                    : (root.tunEnabled
                        ? Kirigami.Theme.positiveTextColor
                        : (root.systemProxy ? Kirigami.Theme.highlightColor : Kirigami.Theme.neutralTextColor))
            }

            ColumnLayout {
                visible: !root.vertical && root.running
                spacing: 0

                PlasmaComponents.Label {
                    font.pixelSize: 10
                    text: "↑ " + root.formatRate(root.upRate)
                }
                PlasmaComponents.Label {
                    font.pixelSize: 10
                    text: "↓ " + root.formatRate(root.downRate)
                }
            }
        }
    }

    fullRepresentation: PlasmaExtras.Representation {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 19
        Layout.minimumHeight: Kirigami.Units.gridUnit * 22
        Layout.preferredWidth: Kirigami.Units.gridUnit * 21
        Layout.preferredHeight: Kirigami.Units.gridUnit * 24

        header: PlasmaExtras.PlasmoidHeading {
            RowLayout {
                anchors.fill: parent
                spacing: Kirigami.Units.smallSpacing

                Kirigami.Heading {
                    Layout.fillWidth: true
                    level: 4
                    text: root.running
                        ? (root.activeProfile.length > 0 ? root.activeProfile : "Clash KDE")
                        : "Clash KDE (Stopped)"
                    elide: Text.ElideRight
                }

                PlasmaComponents.ToolButton {
                    icon.name: "window-new"
                    PlasmaComponents.ToolTip.text: "Open Clash KDE"
                    onClicked: root.runCtl("clash-kde-ctl show")
                }
            }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing

            // Live rates bar
            RowLayout {
                Layout.fillWidth: true
                visible: root.running

                PlasmaComponents.Label {
                    Layout.fillWidth: true
                    color: Kirigami.Theme.positiveTextColor
                    text: "↑ " + root.formatRate(root.upRate)
                }
                PlasmaComponents.Label {
                    Layout.fillWidth: true
                    color: Kirigami.Theme.highlightColor
                    text: "↓ " + root.formatRate(root.downRate)
                }
                PlasmaComponents.Label {
                    color: Kirigami.Theme.disabledTextColor
                    text: root.formatBytes(root.memoryBytes)
                }
            }

            // Mode switcher
            RowLayout {
                Layout.fillWidth: true
                enabled: root.running
                spacing: 2

                Repeater {
                    model: ["rule", "global", "direct"]
                    delegate: PlasmaComponents.ToolButton {
                        required property string modelData
                        Layout.fillWidth: true
                        text: modelData.charAt(0).toUpperCase() + modelData.slice(1)
                        checkable: true
                        checked: root.mode === modelData
                        onClicked: root.runCtl("clash-kde-ctl mode " + modelData)
                    }
                }
            }

            // System proxy & TUN switches
            RowLayout {
                Layout.fillWidth: true
                enabled: root.running

                PlasmaComponents.Switch {
                    Layout.fillWidth: true
                    text: "System Proxy"
                    checked: root.systemProxy
                    onToggled: root.runCtl("clash-kde-ctl proxy " + (checked ? "on" : "off"))
                }

                PlasmaComponents.Switch {
                    text: "TUN"
                    checked: root.tunEnabled
                    onToggled: root.runCtl("clash-kde-ctl tun " + (checked ? "on" : "off"))
                }
            }

            Kirigami.Separator { Layout.fillWidth: true }

            // Group picker + node list
            PlasmaComponents.ComboBox {
                id: groupCombo
                Layout.fillWidth: true
                enabled: root.running && root.groups.length > 0
                model: root.groups
                textRole: "name"
                currentIndex: Math.min(root.selectedGroupIndex, Math.max(0, root.groups.length - 1))
                onActivated: function (idx) {
                    root.selectedGroupIndex = idx;
                }
            }

            PlasmaComponents.ScrollView {
                Layout.fillWidth: true
                Layout.fillHeight: true

                ListView {
                    id: nodeList
                    clip: true
                    readonly property var activeGroup: (root.groups.length > 0 && root.selectedGroupIndex < root.groups.length)
                        ? root.groups[root.selectedGroupIndex]
                        : null
                    model: (activeGroup && activeGroup.members && typeof activeGroup.members.length === "number")
                        ? activeGroup.members
                        : []

                    delegate: PlasmaComponents.ItemDelegate {
                        required property string modelData
                        width: nodeList.width
                        highlighted: nodeList.activeGroup !== null && nodeList.activeGroup.now === modelData
                        text: modelData
                        onClicked: {
                            if (nodeList.activeGroup && nodeList.activeGroup.name) {
                                root.runCtl(
                                    "clash-kde-ctl select "
                                    + root.shellQuote(nodeList.activeGroup.name) + " "
                                    + root.shellQuote(modelData)
                                );
                            }
                        }
                    }
                }
            }
        }
    }
}
