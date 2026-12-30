import QtQuick

// Drop inside any clickable Rectangle/Item to make it keyboard reachable.
// Tab / Shift+Tab come from activeFocusOnTab; h j k l and arrows walk the
// same chain; Return / Enter / Space activate; "m" or Shift+Return is the
// secondary (right/middle click) action. Draws only while focused.
Item {
    id: ring

    signal activated
    signal secondary

    anchors.fill: parent
    z: 100
    activeFocusOnTab: true

    function step(forward) {
        const next = ring.nextItemInFocusChain(forward);
        if (next)
            next.forceActiveFocus(forward ? Qt.TabFocusReason : Qt.BacktabFocusReason);
    }

    Keys.onPressed: e => {
        if (e.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
            return;
        switch (e.key) {
        case Qt.Key_Return:
        case Qt.Key_Enter:
            if (e.modifiers & Qt.ShiftModifier)
                ring.secondary();
            else
                ring.activated();
            break;
        case Qt.Key_Space:
            ring.activated();
            break;
        case Qt.Key_M:
            ring.secondary();
            break;
        case Qt.Key_L:
        case Qt.Key_Right:
        case Qt.Key_J:
        case Qt.Key_Down:
            ring.step(true);
            break;
        case Qt.Key_H:
        case Qt.Key_Left:
        case Qt.Key_K:
        case Qt.Key_Up:
            ring.step(false);
            break;
        default:
            return;
        }
        e.accepted = true;
    }

    Rectangle {
        anchors.fill: parent
        radius: ring.parent && ring.parent.radius !== undefined ? ring.parent.radius : 6
        color: "transparent"
        border.width: ring.activeFocus ? 2 : 0
        border.color: Theme.text
    }
}
