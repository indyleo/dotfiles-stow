import QtQuick

// ListView with j/k + arrows, g/G, Home/End, Return to select.
// h/l leave the list (or call adjust() when `adjustable`).
// Delegates highlight with `ListView.isCurrentItem && ListView.view.activeFocus`.
ListView {
    id: list

    signal activated(int index)
    signal secondary(int index)     // x / Delete
    signal toggled(int index)       // m
    signal adjust(int index, int direction)
    property bool adjustable: false

    activeFocusOnTab: true
    keyNavigationEnabled: false
    highlightMoveDuration: 0
    boundsBehavior: Flickable.StopAtBounds

    function select(i) {
        if (count === 0)
            return;
        currentIndex = Math.max(0, Math.min(count - 1, i));
        positionViewAtIndex(currentIndex, ListView.Contain);
    }
    function move(d) {
        select(currentIndex + d);
    }
    function leave(forward) {
        const next = list.nextItemInFocusChain(forward);
        if (next)
            next.forceActiveFocus(Qt.TabFocusReason);
    }

    onCountChanged: if (currentIndex >= count || currentIndex < 0)
        currentIndex = count > 0 ? 0 : -1

    Keys.onPressed: e => {
        // Keys bubble up from focused children; only act on our own.
        if (!list.activeFocus)
            return;
        switch (e.key) {
        case Qt.Key_J:
        case Qt.Key_Down:
            list.move(1);
            break;
        case Qt.Key_K:
        case Qt.Key_Up:
            list.move(-1);
            break;
        case Qt.Key_G:
            list.select(e.modifiers & Qt.ShiftModifier ? count - 1 : 0);
            break;
        case Qt.Key_Home:
            list.select(0);
            break;
        case Qt.Key_End:
            list.select(count - 1);
            break;
        case Qt.Key_H:
        case Qt.Key_Left:
            if (list.adjustable)
                list.adjust(currentIndex, -1);
            else
                list.leave(false);
            break;
        case Qt.Key_L:
        case Qt.Key_Right:
            if (list.adjustable)
                list.adjust(currentIndex, 1);
            else
                list.leave(true);
            break;
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Space:
            if (currentIndex >= 0)
                list.activated(currentIndex);
            break;
        case Qt.Key_Delete:
        case Qt.Key_X:
            if (currentIndex >= 0)
                list.secondary(currentIndex);
            break;
        case Qt.Key_M:
            if (currentIndex >= 0)
                list.toggled(currentIndex);
            break;
        default:
            return;
        }
        e.accepted = true;
    }
}
