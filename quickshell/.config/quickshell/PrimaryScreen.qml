pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Hyprland

// Single source of truth for "which screen is the primary one".
// The bar and notification toasts use `screen` / `isPrimary()`. Menus,
// pickers and OSDs follow `focused` through FollowFocus.qml.
//
// To re-target everything at once, change `preferredName`:
//   ""            -> fall back to Quickshell.screens[0] (default)
//   "DP-1"        -> use the screen named DP-1, if present
//   "HDMI-A-1"    -> use the screen named HDMI-A-1, if present
//   "1"           -> use Quickshell.screens[1] by index
QtObject {
    property string preferredName: "DP-1"

    readonly property var screen: {
        var screens = Quickshell.screens;
        if (!screens || screens.length === 0)
            return null;

        if (preferredName !== "") {
            // Match by name first
            for (var i = 0; i < screens.length; i++) {
                if (screens[i].name === preferredName)
                    return screens[i];
            }
            // Then by index (numeric string)
            var idx = parseInt(preferredName, 10);
            if (!isNaN(idx) && idx >= 0 && idx < screens.length)
                return screens[idx];
            console.warn("[PrimaryScreen] No screen matching '" + preferredName + "', falling back to screens[0]");
        }

        return screens[0];
    }

    // Where menus and pickers open: the focused Hyprland monitor, or the
    // primary screen if that's unknown (or is the OVERLAY stream output).
    readonly property var focused: {
        var mon = Hyprland.focusedMonitor;
        if (mon && mon.name !== "OVERLAY") {
            var match = Quickshell.screens.find(s => s.name === mon.name);
            if (match)
                return match;
        }
        return screen;
    }

    function isPrimary(s) {
        return s != null && s === screen;
    }
}
