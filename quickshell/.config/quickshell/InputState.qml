pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Shared input state: config, which elements are wanted, and the two helpers.
Singleton {
    id: root

    property var config: ({})
    readonly property string controllerSource: config.controllerSource || "auto"

    // Set by shell.qml from the stream menu.
    property var stream: ({ controller: false, keyboard: false, mouse: false })
    // Monitor name per element while previewing, "" when not.
    property var preview: ({ controller: "", keyboard: "", mouse: "" })
    property bool hidden: false

    function settings(name) {
        return config[name] || {};
    }
    // Stream wins over preview, so a preview can't pull an element off a live stream.
    // The numpad goes wherever the keyboard goes, when it is switched on.
    property var numpadOverride: null
    readonly property bool numpadOn: numpadOverride ?? (settings("numpad").enabled === true)
    function toggleNumpad() {
        numpadOverride = !numpadOn;
    }
    function streaming(name) {
        return stream[name === "numpad" ? "keyboard" : name] === true;
    }
    function monitorFor(name) {
        const n = name === "numpad" ? "keyboard" : name;
        return stream[n] ? "OVERLAY" : preview[n];
    }
    function wanted(name) {
        const off = name === "numpad" ? !numpadOn : settings(name).enabled === false;
        if (hidden || off || monitorFor(name) === "")
            return false;
        if (name === "controller" && controllerSource === "periscope")
            return false;
        return Quickshell.screens.some(s => s.name === monitorFor(name));
    }

    readonly property bool wantController: wanted("controller")
    readonly property bool wantKeyboard: wanted("keyboard")
    readonly property bool wantMouse: wanted("mouse")
    readonly property bool wantNumpad: wanted("numpad")

    // ---- state ----
    property var keys: ({})          // evdev code -> true
    property var pcPad: neutral()
    property var switchPad: neutral()
    property string activePad: "switch"
    readonly property var pad: controllerSource === "pc" ? pcPad
        : controllerSource === "switch" ? switchPad
        : activePad === "pc" ? pcPad : switchPad
    property real mouseX: 0
    property real mouseY: 0
    property int wheel: 0

    function neutral() {
        return { buttons: [], ls: [0, 0], rs: [0, 0] };
    }
    function handle(line) {
        let m;
        try {
            m = JSON.parse(line);
        } catch (e) {
            return;
        }
        if (m.t === "keys") {
            const k = {};
            for (const code of m.down)
                k[code] = true;
            keys = k;
        } else if (m.t === "pad") {
            // In "auto", the pad you touched last is the one shown.
            // The high stick threshold stops a drifting stick taking over.
            if (m.buttons.length || Math.hypot(m.ls[0], m.ls[1]) > 0.5 || Math.hypot(m.rs[0], m.rs[1]) > 0.5)
                activePad = m.src;
            if (m.src === "pc")
                pcPad = m;
            else
                switchPad = m;
        } else if (m.t === "mouse") {
            mouseX = Math.max(-1, Math.min(1, m.dx / 60));
            mouseY = Math.max(-1, Math.min(1, m.dy / 60));
            if (m.wheel)
                wheel = m.wheel > 0 ? 1 : -1;
            mouseRest.restart();
        }
    }
    Timer {
        id: mouseRest
        interval: 120
        onTriggered: {
            root.mouseX = 0;
            root.mouseY = 0;
            root.wheel = 0;
        }
    }

    FileView {
        path: Quickshell.shellPath("input-overlay.json")
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                root.config = JSON.parse(text());
            } catch (e) {
                console.warn("[InputState] bad input-overlay.json:", e);
            }
        }
    }

    // ---- helpers: run only while an element is visible ----
    readonly property string evdevArgs: {
        const kinds = [];
        if (wantKeyboard || wantNumpad)
            kinds.push("keyboard");
        if (wantMouse)
            kinds.push("mouse");
        if (wantController && controllerSource !== "switch")
            kinds.push("gamepad");
        if (!kinds.length)
            return "";
        const a = ["--kinds", kinds.join(","), "--keys", InputLayouts.keyCodes.join(","),
                   "--deadzone", String(config.deadzone ?? 0.08)];
        if (config.swapXY)
            a.push("--swap-xy");
        if (config.includeVirtual)
            a.push("--include-virtual");
        return JSON.stringify(a);
    }
    readonly property string switchArgs: wantController && controllerSource !== "pc" && config.switchAddr
        ? JSON.stringify([config.switchAddr, "--player", String(config.switchPlayer || 0),
                          "--delay", String(config.switchDelayMs || 0),
                          "--deadzone", String(config.deadzone ?? 0.08)])
        : ""

    // Restarts its script when the arguments change or it dies.
    component Helper: Scope {
        id: helper
        property string script
        property string args
        signal stopped

        function restart() {
            proc.running = false;
            helper.stopped();
            if (args !== "")
                delay.restart();
            else
                delay.stop();
        }
        onArgsChanged: restart()

        Timer {
            id: delay
            interval: 200
            onTriggered: {
                if (helper.args === "")
                    return;
                if (proc.running) {
                    delay.restart();
                    return;
                }
                proc.command = ["python3", Quickshell.shellPath(helper.script)].concat(JSON.parse(helper.args));
                proc.running = true;
            }
        }
        Process {
            id: proc
            stdout: SplitParser {
                onRead: line => {
                    if (helper.args !== "")
                        root.handle(line);
                }
            }
            stderr: SplitParser {
                onRead: line => console.warn("[input]", line)
            }
            onExited: {
                helper.stopped();
                if (helper.args !== "")
                    delay.restart();
            }
        }
    }
    Helper {
        script: "scripts/input-events.py"
        args: root.evdevArgs
        onStopped: {
            root.keys = {};
            root.pcPad = root.neutral();
        }
    }
    Helper {
        script: "scripts/switch-input.py"
        args: root.switchArgs
        onStopped: root.switchPad = root.neutral()
    }
}
