import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import QtQuick.Layouts

Item {
    id: root

    property bool active: false
    property string location: ""          // empty = wttr.in IP auto-detect
    property bool fahrenheit: false
    property var report: null
    property bool hasError: false
    property string errorMessage: ""
    readonly property bool loading: weatherProc.running

    readonly property var current: report ? report.current_condition[0] : null
    readonly property string condition: current ? current.weatherDesc[0].value : "--"
    readonly property string weatherIcon: iconFor(condition)
    readonly property var hours: {
        if (!report)
            return [];
        const now = new Date().getHours() * 100;
        const all = [];
        report.weather.slice(0, 2).forEach((day, d) => day.hourly.forEach(h => {
                if (d > 0 || Number(h.time) + 300 > now)
                    all.push(h);
            }));
        return all.slice(0, 8);
    }

    function temp(obj, prefix) {
        if (!obj)
            return "--";
        return fahrenheit ? obj[prefix + "F"] + "°F" : obj[prefix + "C"] + "°C";
    }
    function iconFor(desc) {
        const c = desc.toLowerCase();
        if (c.includes("thunder") || c.includes("storm"))
            return "󰖓";
        if (c.includes("snow"))
            return "󰖘";
        if (c.includes("rain") || c.includes("drizzle"))
            return "󰖗";
        if (c.includes("sun") || c.includes("clear"))
            return "󰖙";
        return "󰖐";
    }
    function refresh() {
        weatherProc.running = false;
        weatherProc.running = true;
    }
    function savePrefs() {
        prefs.setText(JSON.stringify({
            location: location,
            fahrenheit: fahrenheit
        }));
    }

    FileView {
        id: prefs
        path: Quickshell.env("HOME") + "/.cache/quickshell-weather.json"
        blockLoading: true
        printErrors: false
    }
    Component.onCompleted: {
        try {
            const p = JSON.parse(prefs.text());
            location = p.location || "";
            fahrenheit = !!p.fahrenheit;
        } catch (e) {}
        refresh();
    }

    Process {
        id: weatherProc
        command: ["curl", "-s", "-f", "--max-time", "10", "https://wttr.in/" + encodeURIComponent(root.location) + "?format=j1"]
        stdout: StdioCollector {
            onStreamFinished: {
                if (text.trim() === "")
                    return;
                try {
                    const d = JSON.parse(text);
                    if (!d.current_condition)
                        throw new Error("no current_condition");
                    root.report = d;
                    root.hasError = false;
                } catch (e) {
                    root.hasError = true;
                    root.errorMessage = "Couldn't read weather data";
                }
            }
        }
        onExited: code => {
            if (code !== 0) {
                root.hasError = true;
                root.errorMessage = code === 28 ? "Weather request timed out" : "Couldn't reach weather service";
            }
        }
    }

    Timer {
        interval: 600000
        running: true
        repeat: true
        onTriggered: root.refresh()
    }

    PanelWindow {
        id: weatherWindow
        FollowFocus {
            window: weatherWindow
        }
        visible: root.active
        color: "transparent"
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }
        onVisibleChanged: if (visible)
            focusTimer.restart()
        Timer {
            id: focusTimer
            interval: 50
            onTriggered: refreshBtn.children[2].forceActiveFocus()
        }

        MouseArea {
            anchors.fill: parent
            onClicked: root.active = false
        }

        Rectangle {
            width: 520
            height: column.implicitHeight + 32
            anchors.centerIn: parent
            radius: 16
            color: Theme.background
            border.width: 2
            border.color: Theme.info
            Keys.onEscapePressed: root.active = false

            MouseArea {
                anchors.fill: parent
            }

            ColumnLayout {
                id: column
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    margins: 16
                }
                spacing: 10

                Text {
                    text: root.weatherIcon + "  " + root.temp(root.current, "temp_")
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 18
                    font.bold: true
                    Layout.alignment: Qt.AlignHCenter
                }
                Text {
                    text: PrivacyMode.active ? "Weather hidden" : root.condition
                    color: Theme.accent
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 2
                    Layout.alignment: Qt.AlignHCenter
                }
                Text {
                    visible: !!root.current
                    text: root.current ? "Feels " + root.temp(root.current, "FeelsLike") + " · Humidity " + root.current.humidity + "% · Wind " + (root.fahrenheit ? root.current.windspeedMiles + " mph" : root.current.windspeedKmph + " km/h") : ""
                    color: Theme.textMuted
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize - 1
                    Layout.alignment: Qt.AlignHCenter
                }
                Text {
                    visible: root.hasError
                    text: root.errorMessage
                    color: Theme.danger
                    font.family: Theme.fontFamily
                    Layout.alignment: Qt.AlignHCenter
                }
                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 14
                    Repeater {
                        model: root.hours
                        Column {
                            required property var modelData
                            spacing: 4
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: (Number(modelData.time) / 100) + ":00"
                                color: Theme.textMuted
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 2
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: root.iconFor(modelData.weatherDesc[0].value)
                                color: Theme.info
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize + 6
                            }
                            Text {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: root.temp(modelData, "temp")
                                color: Theme.text
                                font.family: Theme.fontFamily
                                font.pixelSize: Theme.fontSize - 1
                            }
                        }
                    }
                }
                Rectangle {
                    // Never show the saved location while privacy is on.
                    visible: !PrivacyMode.active
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    radius: 8
                    color: Theme.surface
                    border.width: 1
                    border.color: locationInput.activeFocus ? Theme.focusBorder : Theme.border
                    TextInput {
                        id: locationInput
                        anchors.fill: parent
                        anchors.margins: 8
                        activeFocusOnTab: true
                        clip: true
                        text: root.location
                        color: Theme.text
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                        onAccepted: {
                            root.location = text.trim();
                            root.savePrefs();
                            root.refresh();
                        }
                    }
                    Text {
                        anchors.fill: locationInput
                        visible: locationInput.text === ""
                        text: "Location (blank = auto), Enter to apply"
                        color: Theme.textMuted
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSize
                    }
                }
                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 10
                    Btn {
                        id: refreshBtn
                        label: root.loading ? "Refreshing…" : "Refresh"
                        onTriggered: root.refresh()
                    }
                    Btn {
                        label: root.fahrenheit ? "°F → °C" : "°C → °F"
                        onTriggered: {
                            root.fahrenheit = !root.fahrenheit;
                            root.savePrefs();
                        }
                    }
                    Btn {
                        label: "Close"
                        onTriggered: root.active = false
                    }
                }
            }
        }
    }
}
