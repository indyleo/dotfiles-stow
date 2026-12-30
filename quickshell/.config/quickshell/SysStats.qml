pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// The only place that calls `sysstats`. The bar and SystemMonitor both
// bind to these properties.
Singleton {
    id: root

    property bool available: true
    property bool detailed: false   // SystemMonitor open: also poll battery/uptime

    property string kernelIcon: ""
    property string kernelText: "..."
    property string cpuIcon: ""
    property string cpuText: "0%"
    property string gpuIcon: "󰢮"
    property string gpuText: "0%"
    property string memIcon: ""
    property string memText: "0%"
    property string diskIcon: "󰋊"
    property string diskText: "0%"
    property string batIcon: "󰢜"
    property string batText: ""
    property bool batVisible: false
    property string uptimeIcon: "󱎫"
    property string uptimeText: ""
    property string ethIcon: "󰲜"
    property string ethText: "Disconnected"
    property bool ethVisible: false
    property string wifiIcon: "󰤮"
    property string wifiText: "Offline"
    property bool wifiVisible: true
    property string tailIcon: "󰈂"
    property string tailText: "Not connected"
    property bool tailVisible: false
    property string weatherIcon: "󰖐"
    property string weatherText: "--"
    property string kbdIcon: "󰌌"
    property string kbdText: "N/A"
    property bool kbdVisible: false

    function apply(key, data) {
        const parts = data.trim().split(/\s+/);
        if (parts[0] === "")
            return;
        root[key + "Icon"] = parts[0];
        if (parts.length >= 2)
            root[key + "Text"] = parts.slice(1).join(" ");

        if (key === "eth")
            root.ethVisible = data.includes("Connected") && !data.includes("Disconnected");
        else if (key === "wifi")
            root.wifiVisible = !(data.includes("Offline") || data.includes("No tool") || data.includes("Disconnected")) || !root.ethVisible;
        else if (key === "tail")
            root.tailVisible = data.includes("Connected") && !data.includes("Not connected");
        else if (key === "kbd")
            root.kbdVisible = !data.includes("N/A");
        else if (key === "bat") {
            const m = root.batText.match(/(\d+(?:\.\d+)?)%/);
            root.batVisible = !!m && parseFloat(m[1]) > 0;
        }
    }

    component Stat: Process {
        property string key
        property string sub: key
        command: ["sysstats", sub]
        stdout: SplitParser {
            onRead: data => root.apply(key, data)
        }
        function poll() {
            running = false;
            running = true;
        }
    }

    Stat { id: cpu; key: "cpu" }
    Stat { id: mem; key: "mem" }
    Stat { id: disk; key: "disk" }
    Stat { id: eth; key: "eth"; sub: "ethernet" }
    Stat { id: wifi; key: "wifi" }
    Stat { id: tail; key: "tail" }
    Stat { id: kbd; key: "kbd" }
    Stat { id: bat; key: "bat"; sub: "battery" }
    Stat { id: uptime; key: "uptime" }
    Stat { id: kernel; key: "kernel" }
    Stat { id: gpu; key: "gpu" }
    Stat { id: weather; key: "weather" }

    Process {
        running: true
        command: ["sh", "-c", "command -v sysstats >/dev/null 2>&1 && echo yes || echo no"]
        stdout: StdioCollector {
            onStreamFinished: {
                root.available = text.trim() === "yes";
                if (root.available)
                    return;
                console.warn("[SysStats] 'sysstats' not found on PATH - stat pills will show N/A");
                for (const k of ["kernel", "cpu", "gpu", "mem", "disk", "eth", "wifi", "tail", "weather", "kbd"])
                    root[k + "Text"] = "N/A";
            }
        }
    }

    Timer {
        interval: 2000
        running: root.available
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            for (const p of [cpu, mem, disk, eth, wifi, tail, kbd])
                p.poll();
            if (root.detailed) {
                bat.poll();
                uptime.poll();
            }
        }
    }
    Timer {
        interval: 60000
        running: root.available
        repeat: true
        triggeredOnStart: true
        onTriggered: {
            kernel.poll();
            gpu.poll();
            weather.poll();
        }
    }
    onDetailedChanged: if (detailed && available) {
        bat.poll();
        uptime.poll();
    }
}
