// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtCore
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Proxies page (start page): displays proxy groups from `get_proxy_view` with
 * collapsible group sections, latency-colored node cards, single/group/all
 * delay testing, sort, search filter, and configurable column layout.
 */
Kirigami.ScrollablePage {
    id: page

    title: I18n.t("kde.nav.proxies")

    property string searchText: ""
    readonly property int maxColumns: 5
    property string sortMode: viewSettings.sortMode // "default" | "delay" | "name"
    property int columnSetting: Math.max(0, Math.min(maxColumns, viewSettings.columns)) // 0 = auto, 1..maxColumns = fixed
    property var collapsedGroups: ({})
    property bool chainMode: false
    property var chainNodes: []

    // The sort order and the column count last chosen are remembered across
    // page switches and restarts: switching pages recreates this one.
    Settings {
        id: viewSettings
        category: "proxiesView"
        property string sortMode: "default"
        property int columns: 0
    }

    onSortModeChanged: viewSettings.sortMode = sortMode
    onColumnSettingChanged: viewSettings.columns = columnSetting

    // The orders the "Sort by" selector offers; `tip` says what each one means.
    readonly property var sortOrders: [
        { "id": "default", "key": "kde.proxies.sortDefault", "tip": "kde.proxies.sortDefaultTip" },
        { "id": "delay", "key": "kde.proxies.sortDelay", "tip": "kde.proxies.sortDelayTip" },
        { "id": "name", "key": "kde.proxies.sortName", "tip": "kde.proxies.sortNameTip" }
    ]

    // Width of the two selectors in the filter bar.
    readonly property int selectorWidth: 130

    readonly property var activeGroups: ProxyStore.visibleGroups(ClashStore.mode)
    readonly property int effectiveColumns: {
        if (columnSetting > 0)
            return columnSetting;
        const w = Math.max(320, page.width - Kirigami.Units.largeSpacing * 4);
        return Math.max(1, Math.min(maxColumns, Math.floor(w / (VergeStore.liteMode ? 190 : 225))));
    }

    actions: [
        Kirigami.Action {
            text: I18n.t("kde.m4.providers") + (ProxyStore.providers.length > 0 ? (" (" + ProxyStore.providers.length + ")") : "")
            icon.name: "cloud-download"
            visible: RunState.coreRunning && ProxyStore.providers.length > 0
            onTriggered: proxyProvidersDialog.open()
        },
        Kirigami.Action {
            text: I18n.t("kde.m4.chainMode")
            icon.name: "link"
            checkable: true
            checked: page.chainMode
            visible: RunState.coreRunning
            onTriggered: page.chainMode = !page.chainMode
        },
        Kirigami.Action {
            text: I18n.t("kde.proxies.testAll")
            icon.name: "kt-start"
            enabled: RunState.coreRunning && page.activeGroups.length > 0 && !Delay.testingAny
            onTriggered: Delay.testAll(page.activeGroups)
        },
        Kirigami.Action {
            text: I18n.t("kde.proxies.refresh")
            icon.name: "view-refresh"
            enabled: RunState.coreRunning && !ProxyStore.loading
            onTriggered: ProxyStore.refresh(true)
        }
    ]

    function toggleChainHop(nodeName: string) {
        const idx = chainNodes.indexOf(nodeName);
        if (idx >= 0) {
            const next = chainNodes.slice();
            next.splice(idx, 1);
            chainNodes = next;
        } else {
            chainNodes = chainNodes.concat([nodeName]);
        }
    }

    function applyChain() {
        const payload = chainNodes.length >= 2 ? { "proxies": chainNodes } : null;
        Api.updateProxyChainConfigInRuntime(payload).then(function () {
            Notice.success(I18n.t("kde.m4.chainMode"), chainNodes.join(" → "));
            ProxyStore.refresh();
        }, function (err) {
            Notice.error(I18n.t("kde.m4.chainMode"), (err && err.detail) ? String(err.detail) : "");
        });
    }

    // Periodic 15-second refresh while this page is visible and the core is up.
    Timer {
        interval: 15000
        repeat: true
        running: page.visible && RunState.coreRunning
        onTriggered: ProxyStore.refresh()
    }

    function isCollapsed(name: string): bool {
        return Boolean(collapsedGroups[name]);
    }

    function toggleCollapsed(name: string) {
        const next = Object.assign({}, collapsedGroups);
        next[name] = !next[name];
        collapsedGroups = next;
    }

    /**
     * Hook of the headless self-test (`--smoke`): the card of the node `nodeName`
     * in the group `groupName`, or null when no such card is on the page.
     */
    function smokeNodeCard(groupName: string, nodeName: string): var {
        for (let g = 0; g < groupsRepeater.count; ++g) {
            const group = groupsRepeater.itemAt(g);
            if (!group || group.groupName !== groupName)
                continue;
            for (let i = 0; i < group.nodes.count; ++i) {
                const card = group.nodes.itemAt(i);
                if (card && card.nodeName === nodeName)
                    return card;
            }
        }
        return null;
    }

    function filteredMembers(group: var): var {
        // Bind to Delay.version when sorting by latency so cards re-order as
        // measurements settle.
        const _dv = Delay.version;
        void _dv;

        if (!group || !group.members || typeof group.members.length !== "number")
            return [];
        const needle = searchText.trim().toLowerCase();
        const resolved = [];
        for (let i = 0; i < group.members.length; ++i) {
            const m = ProxyStore.resolveMember(group.members[i]);
            if (!m)
                continue;
            if (needle.length > 0) {
                const nameHit = m.name.toLowerCase().indexOf(needle) >= 0;
                const typeHit = m.type.toLowerCase().indexOf(needle) >= 0;
                if (!nameHit && !typeHit)
                    continue;
            }
            resolved.push(m);
        }

        if (sortMode === "name") {
            resolved.sort(function (a, b) {
                return a.name.localeCompare(b.name);
            });
        } else if (sortMode === "delay") {
            const gname = String(group.name || "");
            resolved.sort(function (a, b) {
                const da = Delay.delayOf(gname, a);
                const db = Delay.delayOf(gname, b);
                const rankA = da > 0 ? da : (da === -2 ? 99998 : (da === -1 ? 99999 : 100000));
                const rankB = db > 0 ? db : (db === -2 ? 99998 : (db === -1 ? 99999 : 100000));
                if (rankA !== rankB)
                    return rankA - rankB;
                return a.name.localeCompare(b.name);
            });
        }
        return resolved;
    }

    function delayTint(ms: int): color {
        if (ms === -2 || ms === -1)
            return Kirigami.Theme.disabledTextColor;
        if (ms === 0 || ms >= 500)
            return Kirigami.Theme.negativeTextColor;
        if (ms >= 200)
            return Kirigami.Theme.neutralTextColor;
        return Kirigami.Theme.positiveTextColor;
    }

    // Rows the filter bar is laid out on: 1 while all of its controls fit side
    // by side, 2 once the sort selector has to move below the search field, 3
    // only in a very narrow window. Measured on the controls themselves, so it
    // holds for every language and font size.
    readonly property int toolbarRows: {
        const gap = toolbarLayout.columnSpacing;
        const search = filterField.Layout.minimumWidth;
        const sort = sortGroup.implicitWidth;
        const columns = columnGroup.implicitWidth;
        const width = toolbarLayout.width;
        if (width >= search + sort + sortSeparator.implicitWidth + columns + gap * 4)
            return 1;
        if (width >= Math.max(search + columns + gap, sort))
            return 2;
        return 3;
    }

    header: QQC2.ToolBar {
        visible: RunState.coreRunning && ClashStore.mode !== "direct"

        contentItem: GridLayout {
            id: toolbarLayout
            columns: page.toolbarRows === 1 ? 5 : page.toolbarRows
            columnSpacing: Kirigami.Units.smallSpacing
            rowSpacing: Kirigami.Units.smallSpacing

            Kirigami.SearchField {
                id: filterField
                Layout.row: 0
                Layout.column: 0
                Layout.fillWidth: true
                Layout.minimumWidth: 120
                Layout.maximumWidth: 320
                placeholderText: I18n.t("kde.proxies.filterPlaceholder")
                text: page.searchText
                onTextChanged: page.searchText = text
            }

            // Space between the search field and the other controls.
            Item {
                visible: page.toolbarRows === 1
                Layout.fillWidth: true
                Layout.row: 0
                Layout.column: 1
            }

            // What the node cards are ordered by.
            RowLayout {
                id: sortGroup
                Layout.row: page.toolbarRows === 1 ? 0 : 1
                Layout.column: page.toolbarRows === 1 ? 2 : 0
                Layout.columnSpan: page.toolbarRows === 2 ? 2 : 1
                Layout.fillHeight: true
                spacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    text: I18n.t("kde.sortBy") + I18n.colon
                    color: Kirigami.Theme.disabledTextColor
                }

                QQC2.ComboBox {
                    id: sortBox
                    Layout.preferredWidth: page.selectorWidth
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.delay: 500
                    // Says what the chosen order means.
                    QQC2.ToolTip.text: sortBox.currentIndex < page.sortOrders.length ? I18n.t(page.sortOrders[sortBox.currentIndex].tip) : ""
                    model: page.sortOrders.map(function (order) {
                        return { "label": I18n.t(order.key) };
                    })
                    textRole: "label"
                    currentIndex: Math.max(0, page.sortOrders.map(function (order) {
                        return order.id;
                    }).indexOf(page.sortMode))
                    onActivated: function (idx) {
                        if (idx >= 0 && idx < page.sortOrders.length)
                            page.sortMode = page.sortOrders[idx].id;
                    }
                }
            }

            QQC2.ToolSeparator {
                id: sortSeparator
                visible: page.toolbarRows === 1
                Layout.row: 0
                Layout.column: 3
            }

            // How many node cards sit side by side.
            RowLayout {
                id: columnGroup
                Layout.row: page.toolbarRows === 3 ? 2 : 0
                Layout.column: page.toolbarRows === 1 ? 4 : (page.toolbarRows === 2 ? 1 : 0)
                Layout.alignment: page.toolbarRows === 2 ? Qt.AlignRight : Qt.AlignLeft
                Layout.fillHeight: true
                spacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    text: I18n.t("kde.proxies.columns") + I18n.colon
                    color: Kirigami.Theme.disabledTextColor
                }

                QQC2.ComboBox {
                    Layout.preferredWidth: page.selectorWidth
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.delay: 500
                    QQC2.ToolTip.text: page.columnSetting === 0 ? I18n.t("kde.proxies.autoColumnsTip") : ""
                    model: [
                        { "value": 0, "label": I18n.t("kde.proxies.autoColumns") },
                        { "value": 1, "label": I18n.t("kde.proxies.columnsOne") },
                        { "value": 2, "label": I18n.t("kde.proxies.columnsMany", { "count": 2 }) },
                        { "value": 3, "label": I18n.t("kde.proxies.columnsMany", { "count": 3 }) },
                        { "value": 4, "label": I18n.t("kde.proxies.columnsMany", { "count": 4 }) },
                        { "value": 5, "label": I18n.t("kde.proxies.columnsMany", { "count": 5 }) }
                    ]
                    textRole: "label"
                    currentIndex: page.columnSetting
                    onActivated: function (idx) {
                        page.columnSetting = idx;
                    }
                }
            }
        }
    }

    ColumnLayout {
        width: page.width - page.leftPadding - page.rightPadding
        spacing: VergeStore.liteMode ? Kirigami.Units.mediumSpacing : Kirigami.Units.largeSpacing

        // Chain mode bar
        Rectangle {
            Layout.fillWidth: true
            visible: page.chainMode
            implicitHeight: chainRow.implicitHeight + Kirigami.Units.mediumSpacing * 2
            radius: Kirigami.Units.cornerRadius
            color: Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, 0.12)
            border.width: 1
            border.color: Kirigami.Theme.highlightColor

            RowLayout {
                id: chainRow
                anchors.fill: parent
                anchors.margins: Kirigami.Units.mediumSpacing
                spacing: Kirigami.Units.smallSpacing

                QQC2.Label {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    text: page.chainNodes.length > 0
                        ? (I18n.t("kde.m4.chainMode") + ": " + page.chainNodes.join(" → "))
                        : I18n.t("kde.m4.chainHint")
                }

                QQC2.Button {
                    text: I18n.t("kde.m4.chainApply")
                    enabled: page.chainNodes.length >= 2
                    onClicked: page.applyChain()
                }

                QQC2.Button {
                    text: I18n.t("kde.m4.chainClear")
                    onClicked: {
                        page.chainNodes = [];
                        page.applyChain();
                    }
                }
            }
        }

        // Empty / direct / core-stopped states
        Kirigami.PlaceholderMessage {
            Layout.fillWidth: true
            Layout.topMargin: Kirigami.Units.gridUnit * 4
            visible: !RunState.coreRunning || ClashStore.mode === "direct" || page.activeGroups.length === 0
            icon.name: ClashStore.mode === "direct" ? "network-wired" : "globe-symbolic"
            text: !RunState.coreRunning
                ? I18n.t("kde.proxies.coreStopped")
                : (ClashStore.mode === "direct"
                    ? I18n.t("kde.proxies.directModeTitle")
                    : I18n.t("kde.proxies.noGroups"))
            explanation: !RunState.coreRunning
                ? I18n.t("kde.proxies.noGroupsHint")
                : (ClashStore.mode === "direct"
                    ? I18n.t("kde.proxies.directModeHint")
                    : (ProxyStore.lastError.length > 0 ? ProxyStore.lastError : I18n.t("kde.proxies.noGroupsHint")))
        }

        // Proxy groups list
        Repeater {
            id: groupsRepeater
            model: RunState.coreRunning ? page.activeGroups : []

            delegate: Rectangle {
                id: groupCard
                required property var modelData
                readonly property string groupName: String(modelData.name || "")
                readonly property string groupType: String(modelData.type || "")
                readonly property string groupNow: modelData.now ? String(modelData.now) : ""
                readonly property string groupTestUrl: modelData.testUrl ? String(modelData.testUrl) : ""
                readonly property var members: page.filteredMembers(modelData)
                readonly property bool collapsed: page.isCollapsed(groupName)
                readonly property alias nodes: nodeRepeater

                Layout.fillWidth: true
                implicitHeight: groupCol.implicitHeight + Kirigami.Units.largeSpacing * 2
                radius: Kirigami.Units.cornerRadius
                color: Kirigami.Theme.alternateBackgroundColor
                border.width: 1
                border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.12)

                ColumnLayout {
                    id: groupCol
                    anchors.fill: parent
                    anchors.margins: Kirigami.Units.largeSpacing
                    spacing: Kirigami.Units.mediumSpacing

                    // Group header
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing

                        QQC2.ToolButton {
                            icon.name: groupCard.collapsed ? "arrow-right" : "arrow-down"
                            onClicked: page.toggleCollapsed(groupCard.groupName)
                        }

                        Image {
                            visible: VergeStore.enableGroupIcon && Boolean(groupCard.modelData.icon)
                            Layout.preferredWidth: 20
                            Layout.preferredHeight: 20
                            fillMode: Image.PreserveAspectFit
                            asynchronous: true
                            source: groupCard.modelData.icon ? String(groupCard.modelData.icon) : ""
                        }

                        Kirigami.Heading {
                            level: 3
                            text: groupCard.groupName
                            elide: Text.ElideRight
                        }

                        // Group type badge
                        Rectangle {
                            implicitWidth: typeLbl.implicitWidth + 12
                            implicitHeight: typeLbl.implicitHeight + 4
                            radius: 4
                            color: Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, 0.15)

                            QQC2.Label {
                                id: typeLbl
                                anchors.centerIn: parent
                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                color: Kirigami.Theme.highlightColor
                                text: groupCard.groupType
                            }
                        }

                        // Active selection pill
                        QQC2.Label {
                            Layout.fillWidth: true
                            visible: groupCard.groupNow.length > 0
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            color: Kirigami.Theme.disabledTextColor
                            elide: Text.ElideRight
                            text: I18n.t("kde.proxies.selected", { "name": groupCard.groupNow })
                        }

                        Item {
                            Layout.fillWidth: groupCard.groupNow.length === 0
                        }

                        QQC2.Label {
                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                            color: Kirigami.Theme.disabledTextColor
                            text: I18n.t("kde.proxies.nodeCount", { "count": groupCard.members.length })
                        }

                        QQC2.ToolButton {
                            text: I18n.t("kde.proxies.testGroup")
                            icon.name: "kt-start"
                            display: QQC2.AbstractButton.TextBesideIcon
                            onClicked: Delay.testGroup(groupCard.modelData)
                        }
                    }

                    // Node grid
                    GridLayout {
                        Layout.fillWidth: true
                        visible: !groupCard.collapsed && groupCard.members.length > 0
                        columns: page.effectiveColumns
                        columnSpacing: Kirigami.Units.smallSpacing
                        rowSpacing: Kirigami.Units.smallSpacing

                        Repeater {
                            id: nodeRepeater
                            model: groupCard.collapsed ? [] : groupCard.members

                            delegate: Rectangle {
                                id: nodeCard
                                required property var modelData
                                readonly property string nodeName: String(modelData.name || "")
                                readonly property bool isSelected: groupCard.groupNow === nodeName
                                readonly property int nodeDelay: Delay.delayOf(groupCard.groupName, modelData)
                                readonly property alias nameLabel: nodeNameLabel

                                /** Hook of the headless self-test (`--smoke`): stands in for the pointer being over the card. */
                                property bool smokeHovered: false

                                Layout.fillWidth: true
                                Layout.preferredWidth: VergeStore.liteMode ? 175 : 200
                                implicitHeight: VergeStore.liteMode ? 52 : 62
                                radius: Kirigami.Units.cornerRadius
                                color: isSelected
                                    ? Qt.rgba(Kirigami.Theme.highlightColor.r, Kirigami.Theme.highlightColor.g, Kirigami.Theme.highlightColor.b, 0.14)
                                    : (nodeHover.hovered
                                        ? Qt.rgba(Kirigami.Theme.hoverColor.r, Kirigami.Theme.hoverColor.g, Kirigami.Theme.hoverColor.b, 0.10)
                                        : Kirigami.Theme.backgroundColor)
                                border.width: isSelected || (page.chainMode && page.chainNodes.indexOf(nodeName) >= 0) ? 2 : 1
                                border.color: (page.chainMode && page.chainNodes.indexOf(nodeName) >= 0)
                                    ? Kirigami.Theme.positiveTextColor
                                    : (isSelected
                                        ? Kirigami.Theme.highlightColor
                                        : Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.14))

                                HoverHandler {
                                    id: nodeHover
                                }

                                TapHandler {
                                    onTapped: {
                                        if (nodeCard.modelData.kind === "unresolved")
                                            return;
                                        if (page.chainMode)
                                            page.toggleChainHop(nodeCard.nodeName);
                                        else
                                            ProxyStore.switchNode(groupCard.groupName, nodeCard.nodeName);
                                    }
                                }

                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: Kirigami.Units.smallSpacing + 2
                                    spacing: 2

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 4

                                        Kirigami.Icon {
                                            visible: nodeCard.isSelected
                                            Layout.preferredWidth: 14
                                            Layout.preferredHeight: 14
                                            source: "checkmark"
                                            color: Kirigami.Theme.highlightColor
                                        }

                                        // A name too long for the card is cut short, and scrolls
                                        // while the pointer is on the card.
                                        MarqueeLabel {
                                            id: nodeNameLabel
                                            Layout.fillWidth: true
                                            text: nodeCard.nodeName
                                            font.bold: nodeCard.isSelected
                                            active: nodeHover.hovered || nodeCard.smokeHovered
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6

                                        QQC2.Label {
                                            font.pointSize: Kirigami.Theme.smallFont.pointSize
                                            color: Kirigami.Theme.disabledTextColor
                                            text: nodeCard.modelData.type
                                            elide: Text.ElideRight
                                        }

                                        QQC2.Label {
                                            visible: Boolean(nodeCard.modelData.udp)
                                            font.pointSize: Kirigami.Theme.smallFont.pointSize - 1
                                            color: Kirigami.Theme.disabledTextColor
                                            text: "UDP"
                                        }

                                        QQC2.Label {
                                            visible: Boolean(nodeCard.modelData.tfo)
                                            font.pointSize: Kirigami.Theme.smallFont.pointSize - 1
                                            color: Kirigami.Theme.disabledTextColor
                                            text: "TFO"
                                        }

                                        Item {
                                            Layout.fillWidth: true
                                        }

                                        // Clickable latency readout — tests just this node.
                                        QQC2.AbstractButton {
                                            implicitWidth: delayLbl.implicitWidth + 8
                                            implicitHeight: delayLbl.implicitHeight + 4
                                            hoverEnabled: true
                                            onClicked: Delay.testNode(groupCard.groupName, nodeCard.modelData, groupCard.groupTestUrl)

                                            contentItem: QQC2.Label {
                                                id: delayLbl
                                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                                font.bold: nodeCard.nodeDelay > 0
                                                color: page.delayTint(nodeCard.nodeDelay)
                                                text: Delay.formatDelay(nodeCard.nodeDelay)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ---- Proxy Providers Dialog ----
    Kirigami.Dialog {
        id: proxyProvidersDialog
        title: I18n.t("kde.m4.providers")
        preferredWidth: 540
        padding: Kirigami.Units.largeSpacing
        standardButtons: Kirigami.Dialog.Close

        customFooterActions: [
            Kirigami.Action {
                text: I18n.t("proxies.page.provider.actions.updateAll")
                icon.name: "view-refresh"
                enabled: ProxyStore.providers.length > 0
                onTriggered: {
                    for (let i = 0; i < ProxyStore.providers.length; ++i) {
                        const p = ProxyStore.providers[i];
                        if (p && p.name)
                            Api.mihomoUpdateProxyProvider(String(p.name)).then(function () {
                                ProxyStore.refresh();
                            }, function () {});
                    }
                }
            }
        ]

        ColumnLayout {
            spacing: Kirigami.Units.smallSpacing

            Repeater {
                model: ProxyStore.providers

                delegate: Rectangle {
                    id: pCard
                    required property var modelData
                    readonly property int count: (modelData.proxyRecordIds && typeof modelData.proxyRecordIds.length === "number")
                        ? modelData.proxyRecordIds.length
                        : 0

                    Layout.fillWidth: true
                    implicitHeight: pRow.implicitHeight + Kirigami.Units.mediumSpacing * 2
                    radius: Kirigami.Units.cornerRadius
                    color: Kirigami.Theme.alternateBackgroundColor
                    border.width: 1
                    border.color: Qt.rgba(Kirigami.Theme.textColor.r, Kirigami.Theme.textColor.g, Kirigami.Theme.textColor.b, 0.12)

                    RowLayout {
                        id: pRow
                        anchors.fill: parent
                        anchors.margins: Kirigami.Units.mediumSpacing
                        spacing: Kirigami.Units.smallSpacing

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            QQC2.Label {
                                font.bold: true
                                text: String(pCard.modelData.name || "")
                            }

                            QQC2.Label {
                                font.pointSize: Kirigami.Theme.smallFont.pointSize
                                color: Kirigami.Theme.disabledTextColor
                                text: (pCard.modelData.vehicleType || "") + " · "
                                    + I18n.t("kde.proxies.nodeCount", { "count": pCard.count })
                                    + (pCard.modelData.updatedAt ? (" · " + String(pCard.modelData.updatedAt)) : "")
                            }
                        }

                        QQC2.Button {
                            text: I18n.t("proxies.page.provider.actions.update")
                            icon.name: "view-refresh"
                            onClicked: Api.mihomoUpdateProxyProvider(String(pCard.modelData.name || "")).then(function () {
                                Notice.success(I18n.t("kde.m4.providers"), String(pCard.modelData.name || ""));
                                ProxyStore.refresh();
                            }, function (err) {
                                Notice.error(I18n.t("kde.m4.providers"), (err && err.detail) ? String(err.detail) : "");
                            })
                        }
                    }
                }
            }
        }
    }
}
