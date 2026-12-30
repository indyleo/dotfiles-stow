import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io

// Twitch chat, drawn only on the headless OVERLAY output.
PanelWindow {
    id: root

    property bool active: false
    property string channel: Quickshell.env("TWITCH_CHANNEL") || ""
    property int maxMessages: 40
    readonly property var target: Quickshell.screens.find(s => s.name === "OVERLAY") || null

    // No OVERLAY output => never map, so chat can't land on a real monitor.
    visible: active && target !== null
    screen: target
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-stream"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    anchors {
        right: true
        top: true
        bottom: true
    }
    margins {
        right: 24
        top: 24
        bottom: 24
    }
    implicitWidth: 460

    ListModel {
        id: messages
    }

    function nameColor(name) {
        const palette = [Theme.accent, Theme.info, Theme.magenta, Theme.warning, Theme.amber, Theme.blue];
        let h = 0;
        for (let i = 0; i < name.length; i++)
            h = (h * 31 + name.charCodeAt(i)) | 0;
        return palette[Math.abs(h) % palette.length];
    }

    Process {
        running: root.visible && root.channel !== ""
        command: ["python3", Quickshell.shellPath("scripts/twitch-chat.py"), root.channel]
        stdout: SplitParser {
            onRead: line => {
                try {
                    messages.append(JSON.parse(line));
                } catch (e) {
                    return;
                }
                if (messages.count > root.maxMessages)
                    messages.remove(0);
            }
        }
    }
    onActiveChanged: if (!active)
        messages.clear()

    ListView {
        anchors.fill: parent
        model: messages
        spacing: 6
        interactive: false
        verticalLayoutDirection: ListView.TopToBottom
        clip: true
        onCountChanged: Qt.callLater(positionViewAtEnd)

        // Solid bubbles on a transparent window: the green behind them keys out.
        delegate: Rectangle {
            required property string user
            required property string text
            width: ListView.view.width
            height: body.implicitHeight + 16
            radius: 8
            color: Theme.background

            Text {
                id: body
                anchors.fill: parent
                anchors.margins: 8
                textFormat: Text.StyledText
                wrapMode: Text.Wrap
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: 20
                // Chat is untrusted: escape it before it goes into markup.
                function esc(s) {
                    return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
                }
                text: "<b><font color=\"" + root.nameColor(parent.user) + "\">" + esc(parent.user) + "</font></b>: " + esc(parent.text)
            }
        }
    }
}
