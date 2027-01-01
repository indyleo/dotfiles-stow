import QtQuick

// Keeps a hidden window on the focused monitor, and leaves it where it is
// once shown, so an open menu doesn't jump when focus moves.
// `hold` locks the screen early, for work that starts before the window shows.
Binding {
    required property var window
    property bool hold: false

    target: window
    property: "screen"
    value: PrimaryScreen.focused
    when: window !== null && !window.visible && !hold
    restoreMode: Binding.RestoreNone
}
