import QtQuick
import Quickshell
import Quickshell.Wayland

// One click-through window per input element: placement, scale, stretch fix.
PanelWindow {
    id: root

    required property string name
    required property size base          // unscaled content size
    property real xFix: 1                // pre-stretch for a narrower captured monitor
    default property alias content: holder.data

    readonly property var cfg: InputState.settings(name)
    readonly property var target: Quickshell.screens.find(s => s.name === InputState.monitorFor(name)) || null
    readonly property real stretch: InputState.streaming(name) ? xFix : 1

    // The elements on this monitor form one row, left to right in this order. It is
    // centred halfway between the avatar and mid-screen, pushed right if it would
    // cover the avatar, and shrunk if it is wider than the space.
    readonly property var row: {
        const conf = InputState.config.row || {};
        const gap = conf.gap ?? 24;
        const avatar = conf.avatarRight ?? 344;
        const screenWidth = target ? target.width : 2560;
        const on = ["controller", "numpad", "keyboard", "mouse"].filter(n => n === name
            || (InputState.wanted(n) && InputState.monitorFor(n) === InputState.monitorFor(name)));
        const widths = on.map(n => InputLayouts.sizeOf(n).width * (InputState.settings(n).scale || 1) * stretch);
        const total = widths.reduce((a, b) => a + b, 0) + gap * (on.length - 1);
        const min = avatar + gap;
        const max = screenWidth - gap;
        const fit = Math.min(1, (max - min) / total);
        const centre = (avatar + screenWidth / 2) / 2;
        let x = Math.max(min, Math.min(max - total * fit, centre - total * fit / 2));
        for (let i = 0; i < on.indexOf(name); i++)
            x += (widths[i] + gap) * fit;
        return { x: Math.round(x), fit: fit };
    }
    readonly property real sy: (cfg.scale || 1) * row.fit
    readonly property real sx: sy * stretch

    visible: InputState.wanted(name) && target !== null
    screen: target
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "qs-stream"
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}
    anchors {
        left: true
        bottom: true
    }
    margins {
        left: root.row.x
        bottom: (InputState.config.row || {}).bottom ?? 24
    }
    implicitWidth: Math.ceil(base.width * sx)
    implicitHeight: Math.ceil(base.height * sy)

    Item {
        id: holder
        width: root.base.width
        height: root.base.height
        transform: Scale {
            xScale: root.sx
            yScale: root.sy
        }
    }
}
