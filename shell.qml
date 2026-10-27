import Quickshell
import QtQuick
import QtQuick.Layouts

ShellRoot {
    PanelWindow {
        id: bar
        anchors {
            top: true
            left: true
            right: true
        }
        implicitHeight: 36
        color: "#1e1e2e"

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 16
            anchors.rightMargin: 16

            Text {
                text: "❄ Rice • Quickshell"
                color: "#cdd6f4"
                font.bold: true
                font.pixelSize: 13
            }

            Item {
                Layout.fillWidth: true
            }

            Text {
                id: timeDisplay
                text: Qt.formatDateTime(clock.date, "ddd, MMM d  hh:mm:ss")
                color: "#bac2de"
                font.pixelSize: 13

                SystemClock {
                    id: clock
                    precision: SystemClock.Seconds
                }
            }

            Item {
                Layout.fillWidth: true
            }

            Text {
                text: "Arch Linux (Hyprland)"
                color: "#89b4fa"
                font.pixelSize: 13
            }
        }
    }
}
