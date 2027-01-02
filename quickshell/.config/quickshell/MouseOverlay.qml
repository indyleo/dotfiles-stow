import QtQuick

InputElement {
    id: root
    name: "mouse"
    base: InputLayouts.mouseSize

    component Part: Rectangle {
        property bool down: false
        color: down ? Theme.info : Theme.surfaceAlt
        border.width: 2
        border.color: down ? Theme.text : Theme.border
        radius: 8
    }
    function held(code) {
        return InputState.keys[code] === true;
    }

    Rectangle {
        anchors.fill: parent
        radius: 60
        color: Theme.surface
        border.width: 2
        border.color: Theme.border
    }
    Part { x: 14; y: 20; width: 52; height: 80; down: root.held(272) }      // left
    Part { x: 84; y: 20; width: 52; height: 80; down: root.held(273) }      // right
    Part { x: 66; y: 30; width: 18; height: 50; down: root.held(274) }      // middle
    Part { x: 66; y: 12; width: 18; height: 14; down: InputState.wheel > 0 }
    Part { x: 66; y: 84; width: 18; height: 14; down: InputState.wheel < 0 }
    Part { x: 4; y: 108; width: 14; height: 34; down: root.held(276) }      // forward
    Part { x: 4; y: 146; width: 14; height: 34; down: root.held(275) }      // back

    // movement
    Rectangle {
        x: 43
        y: 132
        width: 80
        height: 80
        radius: 40
        color: Theme.background
        Rectangle {
            width: 22
            height: 22
            radius: 11
            color: Theme.info
            x: 29 + InputState.mouseX * 29
            y: 29 + InputState.mouseY * 29
        }
    }
}
