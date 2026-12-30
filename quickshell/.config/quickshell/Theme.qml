pragma Singleton
import QtQuick

// Central theme singleton. Every other .qml file in this directory can
// reference "Theme.xxx" directly with no import statement needed, since
// Quickshell/QML resolves singletons declared in qmldir automatically for
// files in the same folder.
//
// To re-theme the whole shell, edit the values in this file only.
QtObject {
    id: theme

    // ---- Celeste: Aurora Summit palette -------------------------------------
    // Kept as the original cal0..cal15 names so existing code/usages
    // that reference these names read the same way they always have.
    readonly property color cal0: "#0a0612"
    readonly property color cal1: "#1a122e"
    readonly property color cal2: "#322d46"
    readonly property color cal3: "#46435a"
    readonly property color cal4: "#7e8293"
    readonly property color cal5: "#a6aebb"
    readonly property color cal6: "#e2f1f8"
    readonly property color cal7: "#4deeea"
    readonly property color cal8: "#ff9f1c"
    readonly property color cal9: "#d94f90"
    readonly property color cal10: "#ff9f1c"
    readonly property color cal11: "#915a18"
    readonly property color cal12: "#4deeea"
    readonly property color cal13: "#52eb9e"
    readonly property color cal14: "#52eb9e"
    readonly property color cal15: "#cad6e0"

    // ---- Semantic aliases -------------------------------------------
    // Prefer these names in new/refactored code - they describe *role*
    // rather than palette index, so swapping the color scheme later
    // doesn't require re-reading every usage site to know what it meant.
    readonly property color background: cal0
    readonly property color surface: cal1
    readonly property color surfaceAlt: cal2
    readonly property color border: cal3
    readonly property color textMuted: cal4
    readonly property color textSubtle: cal5
    readonly property color text: cal6
    readonly property color info: "#4deeea"
    readonly property color danger: "#ff5d73"
    readonly property color magenta: cal9
    readonly property color warning: "#ff9f1c"
    readonly property color dangerAlt: cal11
    readonly property color blue: "#5aa9ff"
    readonly property color amber: "#f5bc69"
    readonly property color success: cal13
    readonly property color accent: cal14
    readonly property color textAlt: cal15

    // ---- Status section colors ----------------------------------------
    // Each logical section of the stats pill gets one color; all pills in
    // a section share it so related readings read as a group at a glance.
    readonly property color statusCompute: magenta   // Kernel, CPU, GPU          (Celeste Pink)
    readonly property color statusStorage: info   // Memory, Disk               (Icy Cyan)
    readonly property color statusNetwork: success   // Ethernet, WiFi, Tailscale  (Aurora Green)
    readonly property color statusHardware: warning  // Brightness, Keyboard, Battery (Campfire Orange)
    readonly property color statusAudio: amber     // Mic, Volume                (Amber)

    // Common derived/composite colors used by multiple components
    readonly property color osdBgColor: Qt.rgba(surface.r, surface.g, surface.b, 0.85)
    readonly property color overlayDim: "#AA0a0612"

    // Shared defaults for the ad-hoc Rectangle+MouseArea "buttons" and
    // dropdown popups used throughout the shell (PowerButton, pickers,
    // menus, etc). Components still expose their own color properties so
    // individual instances can override these, but the default now comes
    // from one place.
    readonly property color buttonBg: surfaceAlt
    readonly property color buttonHoverBg: border
    readonly property color buttonIcon: accent
    readonly property color buttonText: text

    // Interaction states: hover / focus highlights on buttons, rows and inputs
    readonly property color buttonBorder: border
    readonly property color hoverBorder: accent
    readonly property color focusBorder: accent

    // Returns `c` with a different alpha, e.g. Theme.withAlpha(Theme.background, 0.6)
    function withAlpha(c, a) {
        return Qt.rgba(c.r, c.g, c.b, a);
    }

    readonly property color dropdownBg: background
    readonly property color dropdownBorder: border
    readonly property color dropdownItemHoverBg: surfaceAlt

    // ---- Typography ---------------------------------------------------
    property string fontFamily: "JetBrainsMono Nerd Font"
    property int fontSize: 13
}
