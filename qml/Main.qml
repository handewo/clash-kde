// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtCore
import QtQuick

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * Main application window — idiomatic KDE Kirigami shell.
 *
 * No Home dashboard: active profile, outbound mode, tools, and proxy/TUN
 * switches live in `GlobalToolbar`, live traffic + sparkline + popover live in
 * the sidebar's `TrafficFooter`, and the seven pages start at Proxies (or
 * configured start page).
 */
Kirigami.ApplicationWindow {
    id: root

    readonly property int minSafeWidth: 680
    readonly property int minSafeHeight: 480
    readonly property int defaultWidth: 1020
    readonly property int defaultHeight: 700

    title: I18n.t("kde.app.title")
    minimumWidth: minSafeWidth
    minimumHeight: minSafeHeight
    width: defaultWidth
    height: defaultHeight

    // Hidden during initial load; `boot::init_window` shows the window unless
    // `enable_silent_start` is true.
    visible: false

    property string currentPageId: "proxies"
    property bool _appliedStartPage: false
    property int sidebarWidth: 220
    // Narrower than this and the status card in the sidebar footer no longer fits.
    readonly property int minSidebarWidth: 220
    readonly property int maxSidebarWidth: 360

    /**
     * Whether the application reads from the right, as one does that came up
     * in Arabic or Persian. The window is then mirrored: the sidebar lies at
     * the right of the window, and what comes after a thing lies at its left.
     */
    readonly property bool fromTheRight: Qt.application.layoutDirection === Qt.RightToLeft

    // Persist window geometry and sidebar width with minimum-size sanity bounds.
    Settings {
        id: windowSettings
        category: "window"
        property int savedX: -1
        property int savedY: -1
        property int savedWidth: root.defaultWidth
        property int savedHeight: root.defaultHeight
        property int savedSidebarWidth: 220
    }

    function _restoreGeometry() {
        const w = Math.max(minSafeWidth, Number(windowSettings.savedWidth || defaultWidth));
        const h = Math.max(minSafeHeight, Number(windowSettings.savedHeight || defaultHeight));
        width = w;
        height = h;
        if (windowSettings.savedX >= 0 && windowSettings.savedY >= 0) {
            x = windowSettings.savedX;
            y = windowSettings.savedY;
        }
        sidebarWidth = Math.max(minSidebarWidth, Math.min(maxSidebarWidth, Number(windowSettings.savedSidebarWidth || 220)));
    }

    function _saveGeometry() {
        if (width >= minSafeWidth && height >= minSafeHeight) {
            windowSettings.savedWidth = Math.round(width);
            windowSettings.savedHeight = Math.round(height);
        }
        if (x >= 0 && y >= 0) {
            windowSettings.savedX = Math.round(x);
            windowSettings.savedY = Math.round(y);
        }
        windowSettings.savedSidebarWidth = Math.round(sidebarWidth);
    }

    onWidthChanged: if (visible) _saveGeometry()
    onHeightChanged: if (visible) _saveGeometry()
    onXChanged: if (visible) _saveGeometry()
    onYChanged: if (visible) _saveGeometry()

    // With a tray icon, closing only hides the window: the tray brings it back.
    // Without one it would be unreachable, so closing ends the application.
    onClosing: function (close) {
        _saveGeometry();
        if (Backend.trayAvailable) {
            close.accepted = false;
            root.hide();
        } else {
            Backend.requestQuit();
        }
    }

    onActiveChanged: {
        if (active)
            Bus.onWindowFocus();
    }

    Shortcut {
        sequence: StandardKey.Quit
        context: Qt.ApplicationShortcut
        onActivated: Backend.requestQuit()
    }

    Connections {
        target: VergeStore
        function onConfigChanged() {
            Backend.setColorScheme(VergeStore.themeMode);
            if (root._appliedStartPage || Backend.smoke)
                return;
            if (VergeStore.config && VergeStore.config.start_page) {
                root._appliedStartPage = true;
                const page = String(VergeStore.config.start_page).replace("/", "").toLowerCase();
                if (page && page !== root.currentPageId)
                    root.switchPage(page);
            }
        }
    }

    // Touching `Backend`, `Bus`, and `I18n` during load creates the singletons
    // before `boot::spawn_resolve_with` can emit any event.
    Component.onCompleted: {
        // Kirigami's built-in Ctrl+Q shortcut calls `root.close()`, which hides
        // to the tray instead of quitting; disable it so our shortcut wins.
        root.quitAction.enabled = false;

        const _touchBackend = Backend.ready;
        const _touchBus = Bus.subscribed;
        const _touchI18n = I18n.revision;
        void _touchBackend;
        void _touchBus;
        void _touchI18n;

        Notice.navigate = function (pageId) {
            root.switchPage(pageId);
        };
        Notice.openServiceDialog = function (reason) {
            globalServiceDialog.openWithReason(reason || "");
        };
        _restoreGeometry();
        switchPage("proxies");
    }

    function switchPage(pageId: string) {
        const map = {
            "proxies": proxiesPageComponent,
            "profiles": profilesPageComponent,
            "connections": connectionsPageComponent,
            "rules": rulesPageComponent,
            "logs": logsPageComponent,
            "unlock": unlockPageComponent,
            "settings": settingsPageComponent
        };
        const target = map[pageId];
        if (!target)
            return;
        currentPageId = pageId;
        if (pageStack.depth > 0)
            pageStack.replace(target);
        else
            pageStack.push(target);
    }

    // Kirigami 6 binds `ApplicationWindow.header.x = -contentItem.x` for its
    // Qt 5-era drawer offset; counter-offsetting the inner toolbar keeps it
    // flush at window x=0 across the full width in every drawer state.
    header: Item {
        id: headerContainer
        implicitHeight: globalToolbar.implicitHeight

        GlobalToolbar {
            id: globalToolbar
            x: -headerContainer.x
            width: root.width
        }
    }

    globalDrawer: Kirigami.GlobalDrawer {
        id: navDrawer
        modal: false
        collapsible: false
        width: root.sidebarWidth
        handleVisible: false

        actions: [
            Kirigami.Action {
                text: I18n.t("kde.nav.proxies")
                icon.name: "globe-symbolic"
                checked: root.currentPageId === "proxies"
                onTriggered: root.switchPage("proxies")
            },
            Kirigami.Action {
                text: I18n.t("kde.nav.profiles")
                icon.name: "document-multiple"
                checked: root.currentPageId === "profiles"
                onTriggered: root.switchPage("profiles")
            },
            Kirigami.Action {
                text: I18n.t("kde.nav.connections")
                icon.name: "network-connect"
                checked: root.currentPageId === "connections"
                onTriggered: root.switchPage("connections")
            },
            Kirigami.Action {
                text: I18n.t("kde.nav.rules")
                icon.source: AppIcons.rules
                checked: root.currentPageId === "rules"
                onTriggered: root.switchPage("rules")
            },
            Kirigami.Action {
                text: I18n.t("kde.nav.logs")
                icon.name: "folder-text"
                checked: root.currentPageId === "logs"
                onTriggered: root.switchPage("logs")
            },
            Kirigami.Action {
                text: I18n.t("kde.nav.unlock")
                // An open padlock, as Clash Verge Rev's `unlock.svg` for its page.
                icon.name: "unlock-symbolic"
                checked: root.currentPageId === "unlock"
                onTriggered: root.switchPage("unlock")
            },
            Kirigami.Action {
                text: I18n.t("kde.nav.settings")
                icon.name: "configure"
                checked: root.currentPageId === "settings"
                onTriggered: root.switchPage("settings")
            }
        ]

        footer: TrafficFooter {}
    }

    /**
     * Drag handle along the sidebar's border with the pages to resize the
     * sidebar width. The content item lies against the sidebar, at its right;
     * where the application reads from the right it lies at the sidebar's left
     * and takes the window's width in, so the border is its right edge there.
     */
    MouseArea {
        id: sidebarResizeHandle
        parent: root.contentItem
        x: root.fromTheRight ? parent.width - width / 2 : -width / 2
        width: 6
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        z: 150
        hoverEnabled: true
        cursorShape: Qt.SplitHCursor

        property real pressOriginX: 0
        property int pressWidth: 220

        /** A drag of the handle begins with the pointer at `windowX`, counted across the window. */
        function pressedAt(windowX: real) {
            pressOriginX = windowX;
            pressWidth = root.sidebarWidth;
        }

        /**
         * The drag goes on to `windowX`: the sidebar is as wide as it was, and
         * as much wider as the pointer went away from the edge of the window
         * the sidebar lies at, within its limits.
         */
        function movedTo(windowX: real) {
            const way = root.fromTheRight ? pressOriginX - windowX : windowX - pressOriginX;
            root.sidebarWidth = Math.max(root.minSidebarWidth, Math.min(root.maxSidebarWidth, Math.round(pressWidth + way)));
        }

        onPressed: function (mouse) {
            pressedAt(mapToItem(root.overlay, mouse.x, 0).x);
        }

        onPositionChanged: function (mouse) {
            if (!pressed)
                return;
            movedTo(mapToItem(root.overlay, mouse.x, 0).x);
        }

        onReleased: root._saveGeometry()

        Rectangle {
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            width: 2
            visible: sidebarResizeHandle.containsMouse || sidebarResizeHandle.pressed
            color: Kirigami.Theme.highlightColor
            opacity: sidebarResizeHandle.pressed ? 0.9 : 0.45
        }
    }

    // In-app notice banners above the active page.
    NoticeOverlay {
        parent: root.pageStack
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Kirigami.Units.smallSpacing
        z: 100
    }

    // Loading overlay until `clash://backend-ready` arrives.
    Rectangle {
        parent: root.overlay
        anchors.fill: parent
        visible: !Backend.ready
        color: Kirigami.Theme.backgroundColor
        z: 200

        Kirigami.LoadingPlaceholder {
            anchors.centerIn: parent
            text: I18n.t("kde.app.starting")
        }
    }

    Kirigami.PromptDialog {
        id: startupErrorDialog
        title: I18n.t("kde.app.startupError")
        subtitle: Backend.startupError
        visible: Backend.startupError.length > 0
        standardButtons: Kirigami.Dialog.Ok
    }

    ServiceDialog { id: globalServiceDialog }

    Component { id: proxiesPageComponent; ProxiesPage {} }
    Component { id: profilesPageComponent; ProfilesPage {} }
    Component { id: connectionsPageComponent; ConnectionsPage {} }
    Component { id: rulesPageComponent; RulesPage {} }
    Component { id: logsPageComponent; LogsPage {} }
    Component { id: unlockPageComponent; UnlockPage {} }
    Component { id: settingsPageComponent; SettingsPage {} }

    // Hooks of the headless self-test (`--smoke`) for the Privileged Service
    // dialog, which is opened as the Settings page opens it: what it says about
    // where the service comes from, and a way to close it.
    function smokeServiceSource() {
        return globalServiceDialog.smokeSource();
    }

    function smokeCloseServiceDialog() {
        globalServiceDialog.close();
    }

    /**
     * Hook of the headless self-test: where the sidebar's border with the pages
     * lies across the window, and the handle dragged to resize the sidebar:
     * its left and right edge.
     */
    function smokeSidebarBorder(): var {
        const handle = sidebarResizeHandle.mapToItem(root.overlay, 0, 0);
        return {
            "border": fromTheRight ? width - sidebarWidth : sidebarWidth,
            "sidebarWidth": sidebarWidth,
            "handleLeft": handle.x,
            "handleRight": handle.x + sidebarResizeHandle.width
        };
    }

    /**
     * Hook of the headless self-test: drags the sidebar's handle from `fromX`
     * to `toX`, counted across the window, as the pointer would, without
     * saving the width.
     */
    function smokeDragSidebar(fromX: real, toX: real) {
        sidebarResizeHandle.pressedAt(fromX);
        sidebarResizeHandle.movedTo(toX);
    }

    // The headless self-test (`--smoke`) checks the window from the inside.
    Loader {
        active: Backend.smoke
        sourceComponent: SmokeRunner {
            mainWindow: root
        }
    }
}
