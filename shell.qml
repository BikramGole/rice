import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Bluetooth
import Quickshell.Networking
import QtQuick
import QtQuick.Layouts

ShellRoot {
    // Sysfs watchers for fast & reliable hardware fallback
    FileView {
        id: batCapFile
        path: "/sys/class/power_supply/BAT0/capacity"
        preload: true
    }

    FileView {
        id: batStatFile
        path: "/sys/class/power_supply/BAT0/status"
        preload: true
    }

    FileView {
        id: netOperFile
        path: "/sys/class/net/wlan0/operstate"
        preload: true
    }

    FileView {
        id: btRfkillFile
        path: "/sys/class/rfkill/rfkill3/state"
        preload: true
    }

    // Refresh sysfs states every 3 seconds
    Timer {
        id: refreshTimer
        interval: 3000
        running: true
        repeat: true
        onTriggered: {
            bar.batteryLevel = parseInt(batCapFile.text().trim()) || 100;
            bar.batteryStatus = batStatFile.text().trim();
            bar.isWifiActive = (netOperFile.text().trim() === "up") || Networking.wifiEnabled;
            let btState = btRfkillFile.text().trim();
            bar.isBtActive = (btState === "1") || (Bluetooth.defaultAdapter ? Bluetooth.defaultAdapter.enabled : false);
        }
    }

    PanelWindow {
        id: bar
        anchors {
            top: true
            left: true
            right: true
        }
        implicitHeight: 38
        exclusiveZone: 38
        color: "#181825"

        // Process runner for dispatching commands and launchers
        Process {
            id: cmdRunner
        }

        function switchWorkspace(wsNum) {
            // Prevent workspace_back_and_forth bounce if already on this workspace
            if (Hyprland.focusedWorkspace && Hyprland.focusedWorkspace.id === wsNum) {
                return;
            }
            // Single atomic dispatch via Hyprland IPC
            Hyprland.dispatch("hl.dsp.focus({ workspace = " + wsNum + " })");
        }

        function launchMenu() {
            Hyprland.dispatch("hl.dsp.exec_cmd(\"fuzzel\")");
        }

        // State properties
        property int batteryLevel: 100
        property string batteryStatus: "Full"
        property bool isWifiActive: true
        property bool isBtActive: true

        Component.onCompleted: {
            batteryLevel = parseInt(batCapFile.text().trim()) || 100;
            batteryStatus = batStatFile.text().trim();
            isWifiActive = (netOperFile.text().trim() === "up") || Networking.wifiEnabled;
            let btState = btRfkillFile.text().trim();
            isBtActive = (btState === "1") || (Bluetooth.defaultAdapter ? Bluetooth.defaultAdapter.enabled : false);
        }

        // Bottom subtle border line
        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: "#313244"
        }

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 12

            // ==================== LEFT: Launcher & Workspaces ====================
            RowLayout {
                spacing: 8
                Layout.alignment: Qt.AlignVCenter

                // App Launcher Button
                Rectangle {
                    id: launcherBtn
                    implicitWidth: 32
                    implicitHeight: 28
                    radius: 6
                    color: launcherMouse.containsMouse ? "#45475a" : "#313244"

                    Text {
                        anchors.centerIn: parent
                        text: "󰀻"
                        font.family: "JetBrainsMonoNL Nerd Font Mono"
                        font.pixelSize: 15
                        color: launcherMouse.containsMouse ? "#cdd6f4" : "#89b4fa"
                    }

                    MouseArea {
                        id: launcherMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            bar.launchMenu();
                        }
                    }
                }

                // Workspace Switcher (1 2 3 4 5)
                Row {
                    spacing: 4

                    Repeater {
                        model: [1, 2, 3, 4, 5]

                        Rectangle {
                            id: wsButton
                            required property int modelData
                            required property int index

                            property bool isFocused: Hyprland.focusedWorkspace ? (Hyprland.focusedWorkspace.id === modelData) : (modelData === 1)

                            implicitWidth: 28
                            implicitHeight: 26
                            radius: 6
                            color: isFocused ? "#89b4fa" : (wsMouse.containsMouse ? "#313244" : "transparent")

                            Text {
                                anchors.centerIn: parent
                                text: wsButton.modelData.toString()
                                font.family: "JetBrainsMonoNL Nerd Font Mono"
                                font.pixelSize: 12
                                font.bold: wsButton.isFocused
                                color: wsButton.isFocused ? "#11111b" : (wsMouse.containsMouse ? "#cdd6f4" : "#a6adc8")
                            }

                            MouseArea {
                                id: wsMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    bar.switchWorkspace(wsButton.modelData);
                                }
                            }
                        }
                    }
                }
            }

            // Spacer
            Item {
                Layout.fillWidth: true
            }

            // ==================== MIDDLE: Focused Window Title ====================
            Rectangle {
                Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
                implicitHeight: 26
                implicitWidth: Math.min(windowTitleText.implicitWidth + 24, 460)
                radius: 6
                color: "#1e1e2e"

                Text {
                    id: windowTitleText
                    anchors.centerIn: parent
                    width: parent.implicitWidth - 20
                    text: {
                        if (Hyprland.activeToplevel && Hyprland.activeToplevel.title) {
                            return Hyprland.activeToplevel.title;
                        }
                        return "Desktop";
                    }
                    font.family: "JetBrainsMonoNL Nerd Font Mono"
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    color: "#cdd6f4"
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignHCenter
                }
            }

            // Spacer
            Item {
                Layout.fillWidth: true
            }

            // ==================== RIGHT: WiFi, BT, Battery, Time ====================
            RowLayout {
                spacing: 8
                Layout.alignment: Qt.AlignVCenter

                // WiFi Indicator
                Rectangle {
                    implicitHeight: 26
                    implicitWidth: wifiRow.implicitWidth + 14
                    radius: 6
                    color: "#1e1e2e"

                    RowLayout {
                        id: wifiRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            text: bar.isWifiActive ? "󰤨" : "󰤭"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 13
                            color: bar.isWifiActive ? "#a6e3a1" : "#f38ba8"
                        }

                        Text {
                            text: bar.isWifiActive ? "WiFi" : "Off"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 11
                            color: "#cdd6f4"
                        }
                    }
                }

                // Bluetooth Indicator
                Rectangle {
                    implicitHeight: 26
                    implicitWidth: btRow.implicitWidth + 14
                    radius: 6
                    color: "#1e1e2e"

                    RowLayout {
                        id: btRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            text: bar.isBtActive ? "󰂯" : "󰂲"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 13
                            color: bar.isBtActive ? "#89b4fa" : "#6c7086"
                        }

                        Text {
                            text: bar.isBtActive ? "BT" : "Off"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 11
                            color: "#cdd6f4"
                        }
                    }
                }

                // Battery Indicator
                Rectangle {
                    implicitHeight: 26
                    implicitWidth: batRow.implicitWidth + 14
                    radius: 6
                    color: "#1e1e2e"

                    RowLayout {
                        id: batRow
                        anchors.centerIn: parent
                        spacing: 5

                        Text {
                            text: {
                                if (bar.batteryStatus.toLowerCase().includes("charging")) {
                                    return "󰂄";
                                }
                                if (bar.batteryLevel >= 90) return "󰁹";
                                if (bar.batteryLevel >= 70) return "󰂀";
                                if (bar.batteryLevel >= 50) return "󰁾";
                                if (bar.batteryLevel >= 30) return "󰁼";
                                if (bar.batteryLevel >= 15) return "󰁺";
                                return "󰂃";
                            }
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 13
                            color: {
                                if (bar.batteryStatus.toLowerCase().includes("charging")) return "#a6e3a1";
                                if (bar.batteryLevel <= 20) return "#f38ba8";
                                return "#f9e2af";
                            }
                        }

                        Text {
                            text: bar.batteryLevel + "%"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 11
                            color: "#cdd6f4"
                        }
                    }
                }

                // Time Indicator
                Rectangle {
                    implicitHeight: 26
                    implicitWidth: timeRow.implicitWidth + 16
                    radius: 6
                    color: "#313244"

                    RowLayout {
                        id: timeRow
                        anchors.centerIn: parent
                        spacing: 6

                        Text {
                            text: "󰥔"
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 13
                            color: "#fab387"
                        }

                        Text {
                            text: Qt.formatDateTime(clock.date, "hh:mm A")
                            font.family: "JetBrainsMonoNL Nerd Font Mono"
                            font.pixelSize: 12
                            font.bold: true
                            color: "#cdd6f4"

                            SystemClock {
                                id: clock
                                precision: SystemClock.Minutes
                            }
                        }
                    }
                }
            }
        }
    }
}
