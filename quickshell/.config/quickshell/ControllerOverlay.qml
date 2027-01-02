import QtQuick
import Quickshell

InputElement {
    id: root
    name: "controller"
    readonly property real k: InputLayouts.controllerWidth / InputLayouts.skinSize.width
    base: Qt.size(InputLayouts.controllerWidth, Math.ceil(InputLayouts.skinSize.height * k))

    component Sprite: Image {
        property string file
        source: file ? Qt.resolvedUrl(InputLayouts.skin + file + ".png") : ""
        smooth: true
        mipmap: true
    }

    Item {
        width: InputLayouts.skinSize.width
        height: InputLayouts.skinSize.height
        transform: Scale {
            xScale: root.k
            yScale: root.k
        }

        Sprite {
            file: "body"
        }
        Repeater {
            model: InputLayouts.buttons.concat(InputLayouts.stickButtons)
            Sprite {
                required property var modelData
                file: modelData.img
                x: modelData.x
                y: modelData.y
                visible: InputState.pad.buttons.includes(modelData.n)
            }
        }
        // stick_mode = "stick_on_top"
        Repeater {
            model: InputLayouts.sticks
            Sprite {
                required property var modelData
                file: "stick"
                x: modelData.x + InputState.pad[modelData.n][0] * modelData.range
                y: modelData.y + InputState.pad[modelData.n][1] * modelData.range
            }
        }
    }
}
