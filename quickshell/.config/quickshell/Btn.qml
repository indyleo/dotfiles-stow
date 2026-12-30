import QtQuick

Rectangle {
    id: btn

    property string label
    signal triggered

    implicitWidth: btnText.implicitWidth + 24
    implicitHeight: 30
    radius: 15

    color: Theme.buttonBg
    border.width: 2
    border.color: Theme.border

    Text {
        id: btnText
        anchors.centerIn: parent
        text: btn.label
        color: Theme.text
        font.family: Theme.fontFamily
        font.pixelSize: Theme.fontSize
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: btn.triggered()
    }

    FocusRing {
        onActivated: btn.triggered()
    }
}
