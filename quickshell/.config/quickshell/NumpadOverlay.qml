import QtQuick

InputElement {
    name: "numpad"
    base: InputLayouts.numpadSize

    KeyGrid {
        model: InputLayouts.numpad
    }
}
