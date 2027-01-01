import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Qt5Compat.GraphicalEffects

PanelWindow {
    id: root

    // Colors (same as shell)
    // Colors sourced from the central Theme singleton (Theme.qml)
    readonly property color cal0: Theme.cal0
    readonly property color cal1: Theme.cal1
    readonly property color cal2: Theme.cal2
    readonly property color cal3: Theme.cal3
    readonly property color cal4: Theme.cal4
    readonly property color cal5: Theme.cal5
    readonly property color cal6: Theme.cal6
    readonly property color cal7: Theme.cal7
    readonly property color cal8: Theme.cal8
    readonly property color cal9: Theme.cal9
    readonly property color cal10: Theme.cal10
    readonly property color cal11: Theme.cal11
    readonly property color cal12: Theme.cal12
    readonly property color cal13: Theme.cal13
    readonly property color cal14: Theme.cal14
    readonly property color cal15: Theme.cal15

    property bool active: false
    visible: active

    FollowFocus {
        window: root
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand

    anchors {
        top: true
        bottom: true
        left: true
        right: true
    }

    // Give the window keyboard focus whenever it's shown so the "Close
    // (Esc)" button below actually does what it says. Previously this
    // panel never set WlrKeyboardFocus or claimed focus on any item, so
    // Escape was silently swallowed and only the mouse click / background
    // click could close it.
    onVisibleChanged: if (visible)
        backdrop.forceActiveFocus()

    property string bgUrl: ""
    property var screenshotProvider: null
    property var screenRecorder: null

    signal launch(string what)   // "wifi" | "recorder" | "weather" | "btop"

    // Own temp file, so deleting it can't break the power menu's cached one.
    readonly property string bgFile: "/tmp/qs-sysmon-bg.png"

    onActiveChanged: {
        SysStats.detailed = active;
        if (active) {
            if (!PrivacyMode.active && screenshotProvider)
                screenshotProvider.captureFullForBackground(bgFile);
        } else {
            bgUrl = "";
            rmBg.running = false;
            rmBg.running = true;
        }
    }
    Process {
        id: rmBg
        command: ["rm", "-f", root.bgFile]
    }
    Connections {
        target: root.screenshotProvider
        function onBackgroundCaptured(filePath) {
            if (filePath === root.bgFile && root.active)
                root.bgUrl = "file://" + filePath;
        }
    }

    // All polling lives in SysStats.qml (shared with the bar).
    readonly property string cpuIcon: SysStats.cpuIcon
    readonly property string cpuText: SysStats.cpuText
    readonly property string gpuIcon: SysStats.gpuIcon
    readonly property string gpuText: SysStats.gpuText
    readonly property string memIcon: SysStats.memIcon
    readonly property string memText: SysStats.memText
    readonly property string diskIcon: SysStats.diskIcon
    readonly property string diskText: SysStats.diskText
    readonly property string batIcon: SysStats.batIcon
    readonly property string batText: SysStats.batText
    readonly property bool batVisible: SysStats.batVisible
    readonly property string ethIcon: SysStats.ethIcon
    readonly property string ethText: PrivacyMode.active ? "Hidden" : SysStats.ethText
    readonly property bool ethVisible: SysStats.ethVisible
    readonly property string wifiIcon: SysStats.wifiIcon
    readonly property string wifiText: PrivacyMode.active ? "Hidden" : SysStats.wifiText
    readonly property bool wifiVisible: SysStats.wifiVisible
    readonly property string tailIcon: SysStats.tailIcon
    readonly property string tailText: PrivacyMode.active ? "Hidden" : SysStats.tailText
    readonly property bool tailVisible: SysStats.tailVisible
    readonly property string uptimeIcon: SysStats.uptimeIcon
    readonly property string uptimeText: SysStats.uptimeText
    readonly property string kernelIcon: SysStats.kernelIcon
    readonly property string kernelText: SysStats.kernelText
    readonly property string weatherIcon: SysStats.weatherIcon
    readonly property string weatherText: PrivacyMode.active ? "Hidden" : SysStats.weatherText

    // --- UI ---
    Rectangle {
        id: backdrop
        activeFocusOnTab: true
        Keys.onEscapePressed: root.active = false
        anchors.fill: parent
        color: Theme.background

        Image {
            id: bgImage
            anchors.fill: parent
            source: root.bgUrl
            fillMode: Image.PreserveAspectCrop
            visible: root.bgUrl !== "" && !PrivacyMode.active
            cache: false
            asynchronous: true
        }

        FastBlur {
            anchors.fill: bgImage
            source: bgImage
            radius: 64
            visible: bgImage.visible
        }

        Rectangle {
            anchors.fill: parent
            color: Theme.withAlpha(Theme.background, 0.7)
        }
    }

    // Full‑screen click to close
    MouseArea {
        anchors.fill: parent
        z: 0
        onClicked: root.active = false
    }

    // Centered content
    ColumnLayout {
        anchors.centerIn: parent
        spacing: 20
        width: 600
        z: 1

        Text {
            text: "System Monitor"
            color: Theme.text
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: 26
            font.bold: true
            Layout.alignment: Qt.AlignHCenter
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 16
            StatCard {
                action: "btop"
                icon: root.cpuIcon
                text: root.cpuText
                accent: Theme.magenta
            }
            StatCard {
                icon: root.gpuIcon
                text: root.gpuText
                accent: Theme.magenta
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 16
            StatCard {
                action: "btop"
                icon: root.memIcon
                text: root.memText
                accent: Theme.info
            }
            StatCard {
                icon: root.diskIcon
                text: root.diskText
                accent: Theme.info
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 16
            StatCard {
                visible: root.batVisible
                icon: root.batIcon
                text: root.batText
                accent: Theme.warning
            }
            StatCard {
                icon: root.uptimeIcon
                text: root.uptimeText
                accent: Theme.textSubtle
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 16
            StatCard {
                visible: root.ethVisible
                icon: root.ethIcon
                text: root.ethText
                accent: Theme.success
            }
            StatCard {
                visible: root.wifiVisible
                action: "wifi"
                icon: root.wifiIcon
                text: root.wifiText
                accent: Theme.success
            }
            StatCard {
                visible: root.tailVisible
                icon: root.tailIcon
                text: root.tailText
                accent: Theme.success
            }
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 16
            StatCard {
                readonly property var r: root.screenRecorder
                readonly property bool busy: !!r && (r.recording || r.streaming || r.recordingGif)
                icon: !r ? "󰝚" : r.recording || r.recordingGif ? "󰑊" : r.streaming ? "󰐊" : ""
                text: !r ? "Idle" : r.recording ? "REC" : r.recordingGif ? "GIF" : r.streaming ? "LIVE" : "Idle"
                accent: busy ? Theme.danger : Theme.warning
                action: "recorder"
            }

            StatCard {
                visible: root.weatherText !== ""
                action: "weather"
                icon: root.weatherIcon
                text: root.weatherText
                accent: Theme.info
            }
        }

        RowLayout {
            Layout.fillWidth: true
            StatCard {
                icon: root.kernelIcon
                text: root.kernelText
                accent: Theme.magenta
            }
        }

        // Close button
        Rectangle {
            id: sysMonCloseBtn
            Layout.preferredWidth: 160
            Layout.preferredHeight: 40
            Layout.alignment: Qt.AlignHCenter
            radius: 20
            color: Theme.surfaceAlt
            border.width: 2
            border.color: Theme.border

            Text {
                anchors.centerIn: parent
                text: "Close (Esc)"
                color: Theme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 14
                font.bold: true
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                hoverEnabled: true
                onEntered: {
                    sysMonCloseBtn.color = Theme.buttonHoverBg;
                    sysMonCloseBtn.border.color = Theme.hoverBorder;
                }
                onExited: {
                    sysMonCloseBtn.color = Theme.buttonBg;
                    sysMonCloseBtn.border.color = Theme.border;
                }
                onClicked: root.active = false
            }
            FocusRing {
                onActivated: root.active = false
            }
        }
    }

    // StatCard component
    component StatCard: Rectangle {
        id: card
        property string action: ""
        function run() {
            if (card.action !== "")
                root.launch(card.action);
        }
        // Sits under the labels and stops clicks falling through to the
        // close-on-click backdrop, even on non-clickable cards.
        MouseArea {
            anchors.fill: parent
            cursorShape: card.action !== "" ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: card.run()
        }
        FocusRing {
            onActivated: card.run()
        }

        property string icon: ""
        property string text: ""
        property color accent: Theme.text

        Layout.fillWidth: true
        Layout.preferredHeight: 50
        radius: 12
        color: Theme.surfaceAlt
        border.width: 1
        border.color: accent

        RowLayout {
            anchors.centerIn: parent
            spacing: 10

            Text {
                text: parent.parent.icon
                color: parent.parent.accent
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 18
            }
            Text {
                text: parent.parent.text
                color: Theme.text
                font.family: "JetBrainsMono Nerd Font"
                font.pixelSize: 14
                font.bold: true
            }
        }
    }
}
