// SPDX-FileCopyrightText: 2026 clash-kde contributors
// SPDX-License-Identifier: GPL-3.0-only

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts

import org.kde.kirigami as Kirigami

import io.github.handewo.clash_kde

/**
 * External Controller (TCP address & secret), CORS (`allow-origins`,
 * `allow-private-network`), and external Web UI launcher list (`web_ui_list`).
 */
Kirigami.Dialog {
    id: dialog

    property var webUiList: []

    title: I18n.t("kde.settings.externalCtrlConfig")
    preferredWidth: 580
    padding: Kirigami.Units.largeSpacing
    standardButtons: Kirigami.Dialog.Ok | Kirigami.Dialog.Cancel

    function loadAndOpen() {
        const cfg = VergeStore.config || {};
        const info = ClashStore.info || {};
        enableCtrlCheck.checked = Boolean(cfg.enable_external_controller);
        addrField.text = info.server ? String(info.server) : "127.0.0.1:9097";
        secretField.text = info.secret ? String(info.secret) : "";
        const cors = (ClashStore.baseConfig && ClashStore.baseConfig.externalControllerCors) ? ClashStore.baseConfig.externalControllerCors : {};
        corsPrivateCheck.checked = Boolean(cors.allowPrivateNetwork);
        corsOriginsField.text = (cors.allowOrigins && typeof cors.allowOrigins.length === "number")
            ? cors.allowOrigins.join(", ")
            : "*";
        webUiList = (cfg.web_ui_list && typeof cfg.web_ui_list.length === "number" && cfg.web_ui_list.length > 0)
            ? cfg.web_ui_list.slice()
            : [
                "https://metacubex.github.io/metacubexd/#/setup?http=true&hostname=%host&port=%port&secret=%secret",
                "https://yacd.metacubex.one/?hostname=%host&port=%port&secret=%secret"
            ];
        newWebUiField.text = "";
        open();
    }

    function openWebUi(template: string) {
        const parts = addrField.text.trim().split(":");
        const host = parts[0] || "127.0.0.1";
        const port = parts[1] || "9097";
        const resolved = template
            .replace(/%host/g, encodeURIComponent(host))
            .replace(/%port/g, encodeURIComponent(port))
            .replace(/%secret/g, encodeURIComponent(secretField.text));
        Qt.openUrlExternally(resolved);
    }

    onAccepted: {
        const origins = corsOriginsField.text
            .split(",")
            .map(function (s) { return s.trim(); })
            .filter(function (s) { return s.length > 0; });
        VergeStore.patch({
            "enable_external_controller": enableCtrlCheck.checked,
            "web_ui_list": webUiList
        }).then(function () {
            return ClashStore.patchConfig({
                "external-controller": enableCtrlCheck.checked ? addrField.text.trim() : "",
                "secret": secretField.text,
                "external-controller-cors": {
                    "allow-private-network": corsPrivateCheck.checked,
                    "allow-origins": origins.length > 0 ? origins : ["*"]
                }
            });
        }).then(function () {
            Notice.success(I18n.t("kde.settings.externalCtrlConfig"), "");
        }, function () {});
    }

    ColumnLayout {
        spacing: Kirigami.Units.mediumSpacing

        Kirigami.FormLayout {
            Layout.fillWidth: true

            QQC2.CheckBox {
                id: enableCtrlCheck
                Kirigami.FormData.label: I18n.t("kde.extctrl.tcpController") + I18n.colon
                text: I18n.t("kde.settings.externalController")
            }

            QQC2.TextField {
                id: addrField
                Kirigami.FormData.label: I18n.t("kde.extctrl.listenAddress") + I18n.colon
                Layout.fillWidth: true
                enabled: enableCtrlCheck.checked
            }

            QQC2.TextField {
                id: secretField
                Kirigami.FormData.label: I18n.t("kde.extctrl.secret") + I18n.colon
                Layout.fillWidth: true
                echoMode: TextInput.PasswordEchoOnEdit
                enabled: enableCtrlCheck.checked
            }

            QQC2.CheckBox {
                id: corsPrivateCheck
                Kirigami.FormData.label: I18n.t("kde.extctrl.cors") + I18n.colon
                text: I18n.t("kde.extctrl.allowPrivateNetwork")
                enabled: enableCtrlCheck.checked
            }

            QQC2.TextField {
                id: corsOriginsField
                Kirigami.FormData.label: I18n.t("kde.extctrl.allowOrigins") + I18n.colon
                Layout.fillWidth: true
                enabled: enableCtrlCheck.checked
                placeholderText: "*"
            }
        }

        Kirigami.Separator { Layout.fillWidth: true }

        Kirigami.Heading {
            level: 4
            text: I18n.t("kde.extctrl.webUi")
        }

        RowLayout {
            Layout.fillWidth: true
            QQC2.TextField {
                id: newWebUiField
                Layout.fillWidth: true
                placeholderText: "https://…/?hostname=%host&port=%port&secret=%secret"
            }
            QQC2.Button {
                text: I18n.t("kde.m4.add")
                enabled: newWebUiField.text.trim().length > 0
                onClicked: {
                    dialog.webUiList = dialog.webUiList.concat([newWebUiField.text.trim()]);
                    newWebUiField.text = "";
                }
            }
        }

        Repeater {
            model: dialog.webUiList
            delegate: RowLayout {
                id: webRow
                required property string modelData
                required property int index
                Layout.fillWidth: true

                QQC2.Label {
                    Layout.fillWidth: true
                    elide: Text.ElideMiddle
                    font.pointSize: Kirigami.Theme.smallFont.pointSize
                    text: webRow.modelData
                }

                QQC2.ToolButton {
                    icon.name: "external-link-symbolic"
                    QQC2.ToolTip.visible: hovered
                    QQC2.ToolTip.text: I18n.t("kde.m4.open")
                    onClicked: dialog.openWebUi(webRow.modelData)
                }

                QQC2.ToolButton {
                    icon.name: "edit-delete"
                    onClicked: {
                        const next = dialog.webUiList.slice();
                        next.splice(webRow.index, 1);
                        dialog.webUiList = next;
                    }
                }
            }
        }
    }
}
