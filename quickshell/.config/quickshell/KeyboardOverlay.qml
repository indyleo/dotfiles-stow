import QtQuick

InputElement {
    name: "keyboard"
    base: InputLayouts.keyboardSize

    KeyGrid {
        model: InputLayouts.keyboard
    }
}
