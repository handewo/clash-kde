// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami
import org.kde.quickcharts as Charts

import io.github.handewo.clash_kde

/**
 * Sidebar footer: the active profile with the selected proxy node on a line
 * under its name, above a status card with the live Download / Upload speeds
 * and the egress IP. Clicking opens the traffic popover (1/5/10m history,
 * session totals, connections, memory, IP details).
 *
 * The IP is looked up through the running core whenever what it depends on
 * changes: the profile, the outbound mode, or the node selected in a group.
 */
Item {
    id: footer

    implicitHeight: summaryCard.implicitHeight
    implicitWidth: summaryCard.implicitWidth

    /**
     * Whether the application reads from the right, as one does that came up
     * in Arabic or Persian. The sidebar this footer is in then lies at the
     * right of the window, and what comes after a thing lies at its left.
     */
    readonly property bool fromTheRight: Qt.application.layoutDirection === Qt.RightToLeft

    // ---- The selected proxy ----

    /**
     * The group the egress node is chosen in: `GLOBAL` in the global mode. In
     * the rule mode, the first group the user chooses in, where the profile
     * lists its groups; a group that measures its nodes and picks one by itself
     * often comes above that one. Nothing in the direct mode or with the core
     * stopped.
     */
    readonly property var egressGroup: {
        if (!RunState.coreRunning)
            return null;
        const mode = String(ClashStore.mode || "").toLowerCase();
        if (mode === "direct")
            return null;
        if (mode === "global")
            return ProxyStore.globalGroup ? ProxyStore.globalGroup : null;
        const groups = ProxyStore.visibleGroups(mode);
        let first = null;
        for (let i = 0; i < groups.length; ++i) {
            const group = groups[i];
            if (!group)
                continue;
            if (String(group.type || "") === "Selector")
                return group;
            if (!first)
                first = group;
        }
        return first;
    }

    /** Whether the node is shown: there is a group it is chosen in. */
    readonly property bool showsNode: egressGroup !== null

    /**
     * What that group has selected, and where it leads when that is a group
     * itself: `Auto → Hong Kong 01`. "" while nothing is selected.
     */
    readonly property string selectedProxyText: {
        const groups = ProxyStore.groups;
        const globalGroup = ProxyStore.globalGroup;
        if (!egressGroup)
            return "";
        const chain = [];
        let current = String(egressGroup.now || "");
        // A name seen before would be a profile whose groups lead round in a circle.
        while (current.length > 0 && chain.indexOf(current) < 0) {
            chain.push(current);
            let next = null;
            if (globalGroup && String(globalGroup.name || "") === current) {
                next = globalGroup;
            } else {
                for (let i = 0; i < groups.length; ++i) {
                    if (groups[i] && String(groups[i].name || "") === current) {
                        next = groups[i];
                        break;
                    }
                }
            }
            if (!next)
                break;
            current = String(next.now || "");
        }
        return chain.join(" → ");
    }

    /** Hook of the headless self-test (`--smoke`): the label the node is shown in. */
    readonly property alias nodeNameLabel: nodeName

    // ---- Egress IP ----

    property var ipInfo: null
    property bool ipLoading: false
    property string ipError: ""
    property int _ipRequest: 0
    property int _ipRetryDelay: 10000

    /** The address itself, or "" while it is unknown. */
    readonly property string ipText: ipInfo && ipInfo.ip ? String(ipInfo.ip) : ""

    /** The flag of the country the address is in, as a flag emoji; "" without a country code. */
    readonly property string ipFlag: {
        const info = ipInfo;
        const code = (info && info.country_code) ? String(info.country_code).toUpperCase() : "";
        const first = code.length === 2 ? code.charCodeAt(0) : 0;
        const second = code.length === 2 ? code.charCodeAt(1) : 0;
        if (first < 65 || first > 90 || second < 65 || second > 90)
            return "";
        // Two regional indicator symbols, one per letter of the code.
        return String.fromCodePoint(0x1F1E6 + first - 65, 0x1F1E6 + second - 65);
    }

    /** One line under the address: where it is and who runs it. */
    readonly property string ipWhere: {
        const info = ipInfo;
        if (!info || ipText.length === 0)
            return "";
        return [info.city || info.region || info.country || "", info.isp || ""].filter(Boolean).join("  ·  ");
    }

    /** What the card says in place of an address. */
    readonly property string ipStatusText: {
        if (ipText.length > 0)
            return ipText;
        if (!RunState.coreRunning)
            return "—";
        if (ipError.length > 0)
            return I18n.t("kde.traffic.ipUnavailable");
        return I18n.t("kde.traffic.ipLookingUp");
    }

    /**
     * Everything the egress address depends on. A lookup is scheduled whenever
     * it changes, so switching profile, mode or node updates the card.
     */
    readonly property string egressKey: {
        if (!RunState.coreRunning)
            return "";
        const parts = [ProfilesStore.current, ClashStore.mode];
        const groups = ProxyStore.groups;
        for (let i = 0; i < groups.length; ++i)
            parts.push(String(groups[i].name) + "=" + String(groups[i].now || ""));
        return parts.join("|");
    }

    onEgressKeyChanged: {
        // What was known belongs to the previous egress: forget it, and drop
        // any answer still on its way.
        _ipRequest++;
        ipRetryTimer.stop();
        ipLoading = false;
        ipInfo = null;
        ipError = "";
        _ipRetryDelay = 10000;
        if (egressKey === "")
            ipLookupTimer.stop();
        else
            ipLookupTimer.restart();
    }

    function refreshIp() {
        // The headless self-test has no network to ask.
        if (Backend.smoke || !RunState.coreRunning)
            return;
        const request = ++_ipRequest;
        ipRetryTimer.stop();
        ipLoading = true;
        ipError = "";
        Api.getIpInfo().then(function (info) {
            // A later request has superseded this one.
            if (request !== _ipRequest)
                return;
            ipLoading = false;
            ipInfo = info;
            _ipRetryDelay = 10000;
        }, function (err) {
            if (request !== _ipRequest)
                return;
            ipLoading = false;
            ipInfo = null;
            ipError = (err && err.detail) ? String(err.detail) : I18n.t("kde.tools.lookupFailed");
            // The core may still be coming up or the node may be down: ask again
            // soon, then less and less often.
            ipRetryTimer.interval = _ipRetryDelay;
            _ipRetryDelay = Math.min(_ipRetryDelay * 2, 300000);
            ipRetryTimer.start();
        });
    }

    /** Lets the core settle after a switch before asking for the address. */
    readonly property Timer ipLookupTimer: Timer {
        interval: 1500
        onTriggered: footer.refreshIp()
    }

    /** Asks again after a failed lookup: after 10 s, then at most every 5 minutes. */
    readonly property Timer ipRetryTimer: Timer {
        interval: 10000
        onTriggered: footer.refreshIp()
    }

    // ---- Hooks of the headless self-test (`--smoke`), which has no network ----

    function smokeShowIpInfo(info: var) {
        ipInfo = info;
    }

    function smokeOpenPopover() {
        trafficPopover.open();
    }

    function smokeIsPopoverOpen(): bool {
        return trafficPopover.visible;
    }

    function smokeClosePopover() {
        trafficPopover.close();
    }

    /** The footer's left and right edge across the window. */
    function footerEdges(): var {
        const overlay = QQC2.Overlay.overlay;
        if (!overlay)
            return { "left": 0, "right": footer.width };
        const left = footer.mapToItem(overlay, 0, 0).x;
        return { "left": left, "right": left + footer.width };
    }

    /**
     * Hook of the headless self-test: where the traffic popover lies across the
     * window and how wide it is, and the left and right edge of the footer,
     * which it opens beside.
     */
    function smokePopoverPlace(): var {
        const overlay = QQC2.Overlay.overlay;
        const edges = footerEdges();
        // A popup's x counts from the window's edge the sidebar is at.
        const left = footer.fromTheRight ? (overlay ? overlay.width : 0) - trafficPopover.x - trafficPopover.width : trafficPopover.x;
        return {
            "x": left,
            "width": trafficPopover.width,
            "windowWidth": overlay ? overlay.width : 0,
            "footerLeft": edges.left,
            "footerRight": edges.right,
            "gap": Kirigami.Units.smallSpacing,
            "margin": Kirigami.Units.largeSpacing
        };
    }

    QQC2.ItemDelegate {
        id: summaryCard
        anchors.left: parent.left
        anchors.right: parent.right
        leftPadding: Kirigami.Units.smallSpacing
        rightPadding: Kirigami.Units.smallSpacing
        topPadding: 0
        bottomPadding: Kirigami.Units.mediumSpacing
        hoverEnabled: true
        onClicked: trafficPopover.open()

        background: Rectangle {
            radius: Kirigami.Units.cornerRadius
            color: summaryCard.hovered
                ? Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.06)
                : "transparent"
        }

        contentItem: ColumnLayout {
            spacing: Kirigami.Units.smallSpacing

            Kirigami.Separator {
                Layout.fillWidth: true
            }

            // The active profile with the core status indicator, and the node its
            // traffic leaves through on a line under the name.
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0

                RowLayout {
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing

                    Rectangle {
                        Layout.preferredWidth: 8
                        Layout.preferredHeight: 8
                        radius: 4
                        color: RunState.coreRunning
                            ? Kirigami.Theme.positiveTextColor
                            : Kirigami.Theme.disabledTextColor
                    }

                    QQC2.Label {
                        Layout.fillWidth: true
                        font.bold: true
                        elide: Text.ElideRight
                        text: ProfilesStore.currentProfile
                            ? (ProfilesStore.currentProfile.name || ProfilesStore.currentProfile.uid || I18n.t("kde.toolbar.unnamedProfile"))
                            : I18n.t("kde.toolbar.noProfile")
                    }
                }

                // The node starts under the profile's name, not under its mark. It has
                // the room that is left; a name too long for it scrolls while the
                // pointer is on the card.
                RowLayout {
                    visible: footer.showsNode
                    Layout.fillWidth: true
                    spacing: Kirigami.Units.smallSpacing

                    Item {
                        Layout.preferredWidth: 8
                        Layout.preferredHeight: 1
                    }

                    MarqueeLabel {
                        id: nodeName

                        // The name may be long: the line gives it the room that is left, not what it asks for.
                        Layout.fillWidth: true
                        Layout.preferredWidth: 0
                        text: footer.selectedProxyText.length > 0 ? footer.selectedProxyText : "—"
                        active: summaryCard.hovered
                    }
                }
            }

            // Status card: live speeds over the egress address
            Rectangle {
                Layout.fillWidth: true
                Layout.margins: Kirigami.Units.smallSpacing
                implicitHeight: status.implicitHeight + Kirigami.Units.mediumSpacing * 2
                radius: Kirigami.Units.cornerRadius
                color: Kirigami.Theme.backgroundColor
                border.width: 1
                border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.12)

                ColumnLayout {
                    id: status
                    anchors.fill: parent
                    anchors.margins: Kirigami.Units.mediumSpacing
                    spacing: Kirigami.Units.smallSpacing

                    GridLayout {
                        Layout.fillWidth: true
                        columns: 5
                        rowSpacing: Kirigami.Units.smallSpacing
                        columnSpacing: Kirigami.Units.smallSpacing

                        // The Plasma network monitor uses these two arrows in these two colours.
                        Kirigami.Icon {
                            Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                            Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                            source: "arrow-down"
                            isMask: true
                            color: Kirigami.Theme.highlightColor
                        }
                        QQC2.Label {
                            text: I18n.t("kde.traffic.download")
                            color: Kirigami.Theme.disabledTextColor
                        }
                        Item {
                            Layout.fillWidth: true
                        }
                        QQC2.Label {
                            // The numbers share a right edge and the units a left one,
                            // so the two rows line up whatever the rates are.
                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                            font.bold: true
                            font.features: ({
                                "tnum": 1
                            })
                            text: Traffic.formatBytes(Traffic.down).split(" ")[0]
                        }
                        QQC2.Label {
                            color: Kirigami.Theme.disabledTextColor
                            text: Traffic.formatBytes(Traffic.down).split(" ")[1] + "/s"
                        }

                        Kirigami.Icon {
                            Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                            Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                            source: "arrow-up"
                            isMask: true
                            color: Kirigami.Theme.positiveTextColor
                        }
                        QQC2.Label {
                            text: I18n.t("kde.traffic.upload")
                            color: Kirigami.Theme.disabledTextColor
                        }
                        Item {
                            Layout.fillWidth: true
                        }
                        QQC2.Label {
                            Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                            font.bold: true
                            font.features: ({
                                "tnum": 1
                            })
                            text: Traffic.formatBytes(Traffic.up).split(" ")[0]
                        }
                        QQC2.Label {
                            color: Kirigami.Theme.disabledTextColor
                            text: Traffic.formatBytes(Traffic.up).split(" ")[1] + "/s"
                        }

                        Kirigami.Separator {
                            Layout.fillWidth: true
                            Layout.columnSpan: 5
                            Layout.topMargin: Kirigami.Units.smallSpacing
                            Layout.bottomMargin: Kirigami.Units.smallSpacing
                        }

                        // Egress address: its country's flag, a spinner while it is
                        // looked up, a globe while the core is stopped.
                        Item {
                            id: flagSlot
                            Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                            Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium

                            QQC2.Label {
                                anchors.centerIn: parent
                                visible: footer.ipFlag.length > 0
                                text: footer.ipFlag
                                font.pixelSize: 18
                            }

                            QQC2.BusyIndicator {
                                anchors.fill: parent
                                visible: footer.ipLoading
                                running: visible
                            }

                            Kirigami.Icon {
                                anchors.fill: parent
                                visible: footer.ipFlag.length === 0 && !footer.ipLoading
                                source: footer.ipError.length > 0 ? "network-server-symbolic" : "globe-symbolic"
                            }
                        }
                        QQC2.Label {
                            Layout.columnSpan: 4
                            Layout.fillWidth: true
                            elide: Text.ElideMiddle
                            font.bold: footer.ipText.length > 0
                            font.features: ({
                                "tnum": 1
                            })
                            color: footer.ipText.length > 0 ? Kirigami.Theme.textColor : Kirigami.Theme.disabledTextColor
                            text: footer.ipStatusText
                        }
                        // Starts under the flag rather than under the address: the
                        // whole width of the card for a place and a provider name.
                        QQC2.Label {
                            Layout.columnSpan: 5
                            Layout.fillWidth: true
                            visible: footer.ipWhere.length > 0
                            elide: Text.ElideRight
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            color: Kirigami.Theme.disabledTextColor
                            text: footer.ipWhere
                        }
                    }
                }
            }
        }
    }

    QQC2.Popup {
        id: trafficPopover
        parent: QQC2.Overlay.overlay
        // Beside the sidebar, a small gap from it: at its right, or at its left
        // where the application reads from there. A popup lies as many pixels
        // from the window's edge the sidebar is at as the footer is wide, in
        // either layout. The height is read while the popover still grows.
        x: footer.width + Kirigami.Units.smallSpacing
        y: Math.max(
            Kirigami.Units.largeSpacing,
            Math.min(
                (QQC2.Overlay.overlay ? QQC2.Overlay.overlay.height : 600) - height - Kirigami.Units.largeSpacing,
                footer.mapToItem(QQC2.Overlay.overlay, 0, footer.height - height).y
            )
        )
        width: 360
        padding: Kirigami.Units.largeSpacing
        modal: false
        focus: true
        closePolicy: QQC2.Popup.CloseOnEscape | QQC2.Popup.CloseOnPressOutside

        contentItem: ColumnLayout {
            spacing: Kirigami.Units.mediumSpacing

            RowLayout {
                Layout.fillWidth: true

                Kirigami.Heading {
                    Layout.fillWidth: true
                    level: 4
                    text: I18n.t("kde.traffic.title")
                }

                RowLayout {
                    spacing: 2
                    Repeater {
                        model: [1, 5, 10]
                        delegate: QQC2.ToolButton {
                            required property int modelData
                            text: modelData + "m"
                            checkable: true
                            checked: Traffic.windowMinutes === modelData
                            onClicked: Traffic.windowMinutes = modelData
                        }
                    }
                }
            }

            Charts.LineChart {
                Layout.fillWidth: true
                Layout.preferredHeight: 110
                interpolate: true
                lineWidth: 2
                fillOpacity: 0.18
                yRange {
                    automatic: true
                    from: 0
                    minimum: 1024
                }
                colorSource: Charts.ArraySource {
                    array: [Kirigami.Theme.highlightColor, Kirigami.Theme.positiveTextColor]
                }
                valueSources: [
                    Charts.ArraySource {
                        array: Traffic.windowDown
                    },
                    Charts.ArraySource {
                        array: Traffic.windowUp
                    }
                ]
            }

            GridLayout {
                Layout.fillWidth: true
                columns: 2
                columnSpacing: Kirigami.Units.largeSpacing
                rowSpacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    text: I18n.t("kde.traffic.uploadRate")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.alignment: Qt.AlignRight
                    color: Kirigami.Theme.positiveTextColor
                    text: Traffic.formatRate(Traffic.up)
                }

                QQC2.Label {
                    text: I18n.t("kde.traffic.downloadRate")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.alignment: Qt.AlignRight
                    color: Kirigami.Theme.highlightColor
                    text: Traffic.formatRate(Traffic.down)
                }

                QQC2.Label {
                    text: I18n.t("kde.traffic.totalUploaded")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.alignment: Qt.AlignRight
                    text: Traffic.formatBytes(Traffic.upTotal)
                }

                QQC2.Label {
                    text: I18n.t("kde.traffic.totalDownloaded")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.alignment: Qt.AlignRight
                    text: Traffic.formatBytes(Traffic.downTotal)
                }

                QQC2.Label {
                    text: I18n.t("kde.traffic.activeConnections")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.alignment: Qt.AlignRight
                    text: String(Traffic.activeConnections)
                }

                QQC2.Label {
                    text: I18n.t("kde.traffic.coreMemory")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.alignment: Qt.AlignRight
                    text: Traffic.formatBytes(Traffic.memory)
                }
            }

            Kirigami.Separator {
                Layout.fillWidth: true
            }

            // ---- Egress IP ----
            RowLayout {
                Layout.fillWidth: true

                Kirigami.Heading {
                    Layout.fillWidth: true
                    level: 4
                    text: I18n.t("kde.m4.ipInfo")
                }

                QQC2.BusyIndicator {
                    Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
                    Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
                    visible: footer.ipLoading
                    running: visible
                }

                QQC2.ToolButton {
                    icon.name: "view-refresh"
                    enabled: !footer.ipLoading && RunState.coreRunning
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: I18n.t("kde.m4.refresh")
                    onClicked: footer.refreshIp()
                }
            }

            RowLayout {
                Layout.fillWidth: true
                visible: footer.ipText.length > 0

                QQC2.Label {
                    visible: footer.ipFlag.length > 0
                    text: footer.ipFlag
                    font.pixelSize: 20
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    font.bold: true
                    elide: Text.ElideMiddle
                    text: footer.ipText
                }
            }

            GridLayout {
                Layout.fillWidth: true
                visible: footer.ipText.length > 0
                columns: 4
                columnSpacing: Kirigami.Units.largeSpacing
                rowSpacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    text: I18n.t("kde.traffic.ipCountry")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: footer.ipInfo && footer.ipInfo.country ? String(footer.ipInfo.country) : "—"
                }
                QQC2.Label {
                    text: I18n.t("kde.traffic.ipIsp")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: footer.ipInfo && footer.ipInfo.isp ? String(footer.ipInfo.isp) : "—"
                }

                QQC2.Label {
                    text: I18n.t("kde.traffic.ipRegion")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: footer.ipInfo && footer.ipInfo.region ? String(footer.ipInfo.region) : "—"
                }
                QQC2.Label {
                    text: I18n.t("kde.traffic.ipAsn")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    elide: Text.ElideRight
                    text: footer.ipInfo && footer.ipInfo.asn ? String(footer.ipInfo.asn) : "—"
                }

                QQC2.Label {
                    text: I18n.t("kde.traffic.ipCity")
                    color: Kirigami.Theme.disabledTextColor
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    Layout.columnSpan: 3
                    elide: Text.ElideRight
                    text: footer.ipInfo && footer.ipInfo.city ? String(footer.ipInfo.city) : "—"
                }
            }

            QQC2.Label {
                Layout.fillWidth: true
                visible: footer.ipText.length === 0 && RunState.coreRunning && !footer.ipLoading && footer.ipError.length > 0
                color: Kirigami.Theme.negativeTextColor
                text: I18n.t("kde.tools.lookupFailed")
            }
            QQC2.Label {
                Layout.fillWidth: true
                visible: footer.ipText.length === 0 && RunState.coreRunning && !footer.ipLoading && footer.ipError.length > 0
                wrapMode: Text.WordWrap
                color: Kirigami.Theme.disabledTextColor
                text: footer.ipError
            }
            QQC2.Label {
                Layout.fillWidth: true
                visible: footer.ipText.length === 0 && !footer.ipLoading && footer.ipError.length === 0
                color: Kirigami.Theme.disabledTextColor
                text: footer.ipStatusText
            }
        }
    }
}
