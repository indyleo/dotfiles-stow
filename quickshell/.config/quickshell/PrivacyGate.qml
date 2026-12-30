import QtQuick

// Safety curtain for overlays that can show secrets. Place it where the
// content goes and hide the content with `visible: !gate.blocking`.
Rectangle {
    id: gate

    property string what: "this"
    property bool revealed: false
    readonly property bool blocking: PrivacyMode.active && !revealed
    signal confirmed
    signal cancelled

    function reset() {
        revealed = false;
        if (blocking)
            focusTimer.restart();
    }

    visible: blocking
    width: 360
    height: 150
    radius: 16
    color: Theme.background
    border.width: 2
    border.color: Theme.danger

    Timer {
        id: focusTimer
        interval: 150   // after the host window's own focus timer
        onTriggered: buttons.itemAt(0).grab()   // Cancel first: a stray Enter reveals nothing
    }

    Keys.onEscapePressed: gate.cancelled()

    function reveal() {
        revealed = true;
        confirmed();
    }

    Column {
        anchors.centerIn: parent
        spacing: 14

        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: "Privacy Mode is on. Show " + gate.what + "?"
            color: Theme.text
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
        }
        Row {
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: 12

            Repeater {
                id: buttons
                model: ["Cancel", "Show"]
                Rectangle {
                    id: b
                    required property string modelData
                    required property int index
                    width: 110
                    height: 32
                    radius: 16
                    color: index === 1 ? Theme.danger : Theme.buttonBg
                    function grab() {
                        ring.forceActiveFocus();
                    }
                    function run() {
                        if (index === 1)
                            gate.reveal();
                        else
                            gate.cancelled();
                    }
                    Text {
                        anchors.centerIn: parent
                        text: b.modelData
                        color: b.index === 1 ? Theme.background : Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: b.run()
                    }
                    FocusRing {
                        id: ring
                        onActivated: b.run()
                    }
                }
            }
        }
    }
}
