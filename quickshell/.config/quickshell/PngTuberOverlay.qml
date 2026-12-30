import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io

// Mic-reactive avatar, drawn only on the headless OVERLAY output.
PanelWindow {
    id: root

    property bool active: false
    property bool micMuted: false
    property real threshold: 0.035
    property bool talking: false
    readonly property var target: Quickshell.screens.find(s => s.name === "OVERLAY") || null

    visible: active && target !== null
    screen: target
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-stream"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    anchors {
        left: true
        bottom: true
    }
    margins {
        left: 24
        bottom: 24
    }
    implicitWidth: 320
    implicitHeight: 340

    onMicMutedChanged: if (micMuted)
        talking = false
    onVisibleChanged: talking = false

    Process {
        running: root.visible && !root.micMuted
        command: ["python3", Quickshell.shellPath("scripts/mic-level.py")]
        stdout: SplitParser {
            onRead: line => {
                if (parseFloat(line) >= root.threshold) {
                    root.talking = true;
                    hold.restart();
                }
            }
        }
    }
    Timer {
        id: hold
        interval: 180      // keeps the mouth open between syllables
        onTriggered: root.talking = false
    }

    component Avatar: AnimatedImage {
        id: av
        property string base
        // try .gif, then .png
        property string ext: "gif"
        anchors.fill: parent
        source: Qt.resolvedUrl("assets/pngtuber/" + base + "." + ext)
        fillMode: Image.PreserveAspectFit
        onStatusChanged: if (status === AnimatedImage.Error && ext === "gif")
            ext = "png"
    }

    Item {
        id: figure
        width: 300
        height: 300
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: root.talking ? 18 : 0
        scale: root.talking ? 1.04 : 1.0
        transformOrigin: Item.Bottom
        Behavior on anchors.bottomMargin {
            NumberAnimation {
                duration: 90
                easing.type: Easing.OutQuad
            }
        }
        Behavior on scale {
            NumberAnimation {
                duration: 90
            }
        }

        Avatar {
            id: idle
            base: "idle"
            visible: !root.talking || talk.status !== AnimatedImage.Ready
        }
        Avatar {
            id: talk
            base: "talking"
            visible: root.talking && status === AnimatedImage.Ready
        }

        // Fallback face when no art is installed.
        Rectangle {
            visible: idle.status === AnimatedImage.Error
            anchors.centerIn: parent
            width: 220
            height: 220
            radius: 110
            color: Theme.surface
            border.width: 6
            border.color: Theme.accent
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 70
                spacing: 50
                Repeater {
                    model: 2
                    Rectangle {
                        width: 22
                        height: 22
                        radius: 11
                        color: Theme.text
                    }
                }
            }
            Rectangle {
                anchors.horizontalCenter: parent.horizontalCenter
                y: 140
                width: 70
                height: root.talking ? 36 : 8
                radius: height / 2
                color: Theme.text
            }
        }
    }
}
