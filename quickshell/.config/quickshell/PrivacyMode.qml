pragma Singleton
import QtQuick
import Quickshell

// Single source of truth for Privacy / Stream Mode.
Singleton {
    id: root

    property bool active: false
    property bool _auto: false

    function set(on) {
        root._auto = false;
        root.active = on === true;
    }
    function toggle() {
        root.set(!root.active);
    }

    // Used by the recorder: engages privacy for a capture and releases it
    // afterwards, but never turns off a mode you had switched on by hand.
    function capture(on) {
        if (on && !root.active) {
            root.set(true);
            root._auto = true;
        } else if (!on && root._auto) {
            root.set(false);
        }
    }
}
