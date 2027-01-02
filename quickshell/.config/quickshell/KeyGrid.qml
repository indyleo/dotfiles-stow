import QtQuick

Repeater {
    id: grid

    Rectangle {
        required property var modelData
        readonly property bool down: InputState.keys[modelData.c] === true
        x: modelData.x * InputLayouts.keyUnit + 2
        y: modelData.y * InputLayouts.keyUnit + 2
        width: modelData.w * InputLayouts.keyUnit - 4
        height: modelData.h * InputLayouts.keyUnit - 4
        radius: 7
        color: down ? Theme.info : Theme.surface
        border.width: 2
        border.color: down ? Theme.text : Theme.border

        Text {
            anchors.fill: parent
            anchors.margins: 3
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            fontSizeMode: Text.Fit
            minimumPixelSize: 9
            text: parent.modelData.l
            color: parent.down ? Theme.background : Theme.text
            font.family: Theme.fontFamily
            font.pixelSize: 16
            font.bold: true
        }
    }
}
