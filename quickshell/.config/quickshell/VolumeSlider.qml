import QtQuick

// Click/drag/wheel volume slider with a 100% tick and overdrive colouring.
// Keyboard: h/l or Left/Right adjust, j/k or Up/Down move focus,
// Return/m mute, 0 resets to 100%.
Item {
    id: root

    property real value: 0.0
    property real maxValue: 1.5     // pipewire allows >1.0 ("overdrive")
    property real step: 0.05
    property bool muted: false

    property color trackColor: Theme.buttonBg
    property color fillColor: Theme.accent
    property color overdriveColor: Theme.warning
    property color mutedFillColor: Theme.border
    readonly property color currentColor: muted ? mutedFillColor : (value > 1.001 ? overdriveColor : fillColor)

    signal moved(real newValue)
    signal muteRequested

    implicitHeight: 16
    activeFocusOnTab: true
    clip: true

    readonly property real ratio: {
        const v = root.value, m = root.maxValue;
        if (!isFinite(v) || !isFinite(m) || m <= 0)
            return 0;
        return Math.max(0, Math.min(1, v / m));
    }

    function nudge(dir) {
        const v = isFinite(root.value) ? root.value : 0;
        root.moved(Math.max(0, Math.min(root.maxValue, v + dir * root.step)));
    }
    function focusStep(forward) {
        const n = root.nextItemInFocusChain(forward);
        if (n)
            n.forceActiveFocus(Qt.TabFocusReason);
    }

    Keys.onPressed: e => {
        switch (e.key) {
        case Qt.Key_L:
        case Qt.Key_Right:
            root.nudge(1);
            break;
        case Qt.Key_H:
        case Qt.Key_Left:
            root.nudge(-1);
            break;
        case Qt.Key_J:
        case Qt.Key_Down:
            root.focusStep(true);
            break;
        case Qt.Key_K:
        case Qt.Key_Up:
            root.focusStep(false);
            break;
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_M:
            root.muteRequested();
            break;
        case Qt.Key_0:
            root.moved(1.0);
            break;
        default:
            return;
        }
        e.accepted = true;
    }

    Rectangle {
        id: track
        anchors.verticalCenter: parent.verticalCenter
        width: parent.width
        height: 6
        radius: 3
        color: root.trackColor

        Rectangle {
            height: parent.height
            radius: 3
            width: track.width * root.ratio
            color: root.currentColor
        }
    }

    Rectangle {
        visible: root.maxValue > 1.0
        x: Math.round(root.width / root.maxValue) - 1
        width: 2
        height: 14
        anchors.verticalCenter: parent.verticalCenter
        color: Theme.textSubtle
    }

    Rectangle {
        width: 14
        height: 14
        radius: 7
        color: root.currentColor
        border.width: 2
        border.color: root.activeFocus ? Theme.text : Theme.background
        anchors.verticalCenter: parent.verticalCenter
        x: Math.max(0, Math.min(root.width - width, (track.width * root.ratio) - width / 2))
    }

    MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        property real before: 0
        property double lastPress: 0

        onPressed: mouse => {
            // Remember where we were so a double-click can mute without
            // leaving the volume at wherever the clicks landed.
            const now = Date.now();
            if (now - lastPress > 400)
                before = root.value;
            lastPress = now;
            updateFromX(mouse.x);
        }
        onPositionChanged: mouse => {
            if (pressed)
                updateFromX(mouse.x);
        }
        onDoubleClicked: {
            root.moved(before);
            root.muteRequested();
        }
        onWheel: wheel => root.nudge(wheel.angleDelta.y > 0 ? 1 : -1)

        function updateFromX(x) {
            root.moved(Math.max(0, Math.min(1, x / root.width)) * root.maxValue);
        }
    }
}
