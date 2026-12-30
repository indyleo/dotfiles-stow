pragma Singleton
import QtQuick
import Quickshell

// Lets any component raise a toggle OSD. shell.qml draws it.
Singleton {
    signal toggleRequested(string label, string state, bool active, color accent, int timeout)

    function toggle(label, state, active, accent, timeout) {
        toggleRequested(label, state, active, accent, timeout || 0);
    }
}
