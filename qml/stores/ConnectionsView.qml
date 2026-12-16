// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound
pragma Singleton

import QtCore
import QtQuick

/**
 * What the user chose on the Connections page and expects to find again: the
 * widths of the table's columns.
 *
 * One object for the whole application. The page is built anew on every visit,
 * and a new one must find the widths at once: with a Settings object of its
 * own, it would miss the widths the previous page had not written out yet.
 */
QtObject {
    id: store

    // Host is not among them: it takes the width the others leave.
    readonly property var defaultWidths: ({
        "network": 56,
        "rule": 164,
        "chain": 164,
        "process": 96,
        "traffic": 100
    })
    readonly property var minWidths: ({
        "network": 56,
        "rule": 90,
        "chain": 90,
        "process": 64,
        "traffic": 84
    })
    readonly property var maxWidths: ({
        "network": 120,
        "rule": 560,
        "chain": 560,
        "process": 320,
        "traffic": 200
    })

    // The widths as last set, kept for the next start. 0 stands for the default.
    // A QtObject has no children of its own, so this is a property.
    readonly property Settings stored: Settings {
        id: settings

        category: "connectionsColumns"
        property int network: 0
        property int rule: 0
        property int chain: 0
        property int process: 0
        property int traffic: 0
    }

    // The widths in use.
    property int network: defaultWidths.network
    property int rule: defaultWidths.rule
    property int chain: defaultWidths.chain
    property int process: defaultWidths.process
    property int traffic: defaultWidths.traffic

    // The stored widths have been read in by the time this runs.
    Component.onCompleted: {
        network = _withinLimits("network", settings.network);
        rule = _withinLimits("rule", settings.rule);
        chain = _withinLimits("chain", settings.chain);
        process = _withinLimits("process", settings.process);
        traffic = _withinLimits("traffic", settings.traffic);
    }

    function width(name: string): int {
        switch (name) {
        case "network": return network;
        case "rule": return rule;
        case "chain": return chain;
        case "process": return process;
        case "traffic": return traffic;
        default: return 0;
        }
    }

    /** Gives a column a width and keeps it for the next start. */
    function setWidth(name: string, width: int): void {
        const next = Math.round(width);
        switch (name) {
        case "network":
            network = next;
            settings.network = next;
            break;
        case "rule":
            rule = next;
            settings.rule = next;
            break;
        case "chain":
            chain = next;
            settings.chain = next;
            break;
        case "process":
            process = next;
            settings.process = next;
            break;
        case "traffic":
            traffic = next;
            settings.traffic = next;
            break;
        default:
            break;
        }
    }

    /** A stored width (0 for none) as far as it is within the limits, the default otherwise. */
    function _withinLimits(name: string, stored: int): int {
        if (stored <= 0)
            return defaultWidths[name];
        return Math.max(minWidths[name], Math.min(maxWidths[name], stored));
    }
}
