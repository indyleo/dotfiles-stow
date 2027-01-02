import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import QtQuick.Layouts

// Screen Recording & Streaming controller (Hyprland/Wayland only).
// Native replacement for the old rofi/dmenu-driven bash script: monitor
// selection now happens in a bar-styled overlay instead of shelling out,
// and record/stream are direct IPC-callable toggles.
Item {
    id: root

    // --- Public state (bind these to a bar indicator if you want one) ---
    property bool recording: false
    property bool streaming: false
    property bool recordingGif: false
    property string recordingOutput: ""
    property string streamingOutput: ""
    property string gifOutput: ""

    signal recordingStarted(string output)
    signal recordingStopped
    signal streamingStarted(string output)
    signal streamingStopped
    signal gifStarted(string output)
    signal gifStopped
    signal actionFailed(string reason)

    // Colors/font sourced from the central Theme singleton (Theme.qml)
    property string fontFamily: Theme.fontFamily
    property int fontSize: Theme.fontSize
    readonly property color cal0: Theme.cal0
    readonly property color cal2: Theme.cal2
    readonly property color cal3: Theme.cal3
    readonly property color cal6: Theme.cal6
    readonly property color cal14: Theme.cal14
    readonly property color cal10: Theme.cal10
    readonly property color cal8: Theme.danger

    property var audio: null           // AudioController, set by shell.qml
    readonly property bool micMuted: !!audio && audio.micMuted

    // ---- stream overlays (toggles persist for the session) ----
    property bool overlayController: false
    property bool overlayKeyboard: false
    property bool overlayMouse: false
    property bool overlayChat: false
    property bool overlayAvatar: false
    readonly property bool anyOverlay: overlayController || overlayKeyboard || overlayMouse || overlayChat || overlayAvatar
    property var periscopeCommand: ["periscope"]
    property bool includeMicInStream: true

    onRecordingChanged: Osd.toggle("REC", recording ? "● REC" : "STOPPED", recording, recording ? Theme.danger : Theme.info)
    onStreamingChanged: Osd.toggle("LIVE", streaming ? "● LIVE" : "ENDED", streaming, streaming ? Theme.danger : Theme.info)
    onRecordingGifChanged: Osd.toggle("GIF", recordingGif ? "● REC" : "STOPPED", recordingGif, recordingGif ? Theme.danger : Theme.info)

    // Called by the stop* functions only. An unexpected exit deliberately
    // leaves Privacy Mode on: you may still believe you're live.
    function _releasePrivacy() {
        if (!recording && !streaming && !recordingGif)
            PrivacyMode.capture(false);
    }

    function closeOverlays() {
        monitorPicker.dismiss();
        actionPicker.dismiss();
        overlayMenu.dismiss();
    }

    readonly property int fpsRecord: 60
    readonly property int fpsStream: 30
    readonly property int fpsGif: 15   // GIFs get large fast; a lower framerate keeps file size sane
    readonly property string streamServer: "ingest.global-contribute"

    readonly property string recPidFile: "/tmp/qs-recpid"
    readonly property string streamPidFile: "/tmp/qs-streampid"
    readonly property string gifPidFile: "/tmp/qs-gifpid"

    property bool hasNvidia: false
    property string videoCodec: "libx264"

    property var _pendingAction: null   // "record" | "stream"

    Component.onCompleted: {
        nvidiaCheckProc.running = true;

        depCheckProc.command = ["sh", "-c", "for c in wf-recorder ffmpeg parec notify-send pactl hyprctl slurp; do command -v \"$c\" >/dev/null || echo \"$c\"; done"];
        depCheckProc.running = true;
    }

    Process {
        id: nvidiaCheckProc
        command: ["sh", "-c", "[ -e /dev/nvidiactl ]"]
        onExited: (code, status) => {
            root.hasNvidia = (code === 0);
            root.videoCodec = root.hasNvidia ? "h264_nvenc" : "libx264";
        }
    }

    Process {
        id: depCheckProc
        stdout: StdioCollector {
            onStreamFinished: {
                var missing = text.trim().split("\n").filter(l => l !== "");
                if (missing.length > 0)
                    console.warn("[ScreenRecorder] Missing dependencies:", missing.join(", "));
            }
        }
    }

    // ------------------------------------------------------------
    // Public entry points
    // ------------------------------------------------------------

    function toggleRecord(useArea) {
        if (root.recording) {
            stopRecord();
            return;
        }
        beginAction("record", useArea === true);
    }

    function toggleStream() {
        if (root.streaming) {
            stopStream();
            return;
        }
        beginAction("stream", false);   // streaming is always full-output; area selection isn't supported for it
    }

    function toggleGif(useArea) {
        if (root.recordingGif) {
            stopGif();
            return;
        }
        beginAction("gif", useArea === true);
    }

    // ------------------------------------------------------------
    // Monitor discovery (only prompts if there's more than one), or
    // slurp-based area selection when useArea is true
    // ------------------------------------------------------------

    function beginAction(kind, useArea) {
        root._pendingAction = kind;
        if (useArea) {
            slurpProc.running = false;
            slurpProc.running = true;
        } else {
            monitorInfoProc.running = false;
            monitorInfoProc.running = true;
        }
    }

    Process {
        id: slurpProc
        command: ["slurp"]
        stdout: StdioCollector {
            onStreamFinished: {
                var geometry = text.trim();
                if (geometry === "") {
                    // Empty output means the user cancelled (Escape) or slurp
                    // isn't installed; either way there's nothing to record.
                    if (root._pendingAction !== null) {
                        root.actionFailed("area selection cancelled");
                        root._pendingAction = null;
                    }
                    return;
                }
                root.runPendingAction(geometry, true);
            }
        }
    }

    Process {
        id: monitorInfoProc
        command: ["hyprctl", "monitors", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                var monitors = [];
                try {
                    monitors = JSON.parse(text);
                } catch (e) {
                    root.actionFailed("could not read monitor list");
                    root._pendingAction = null;
                    return;
                }
                monitors = (monitors || []).filter(m => m.name !== "OVERLAY");
                if (monitors.length === 0) {
                    root.actionFailed("no displays found");
                    root._pendingAction = null;
                    return;
                }
                if (monitors.length === 1) {
                    root.runPendingAction(monitors[0].name, false);
                } else {
                    monitorPicker.open(monitors);
                }
            }
        }
    }

    function runPendingAction(target, isGeometry) {
        if (root._pendingAction === "record")
            startRecord(target, isGeometry === true);
        else if (root._pendingAction === "stream")
            startStream(target);
        else if (root._pendingAction === "gif")
            startGif(target, isGeometry === true);
        root._pendingAction = null;
    }

    // ------------------------------------------------------------
    // Audio source (always resolved fresh, mirrors the original script)
    // ------------------------------------------------------------

    function withAudioSource(callback) {
        sinkProc.callback = callback;
        sinkProc.command = ["sh", "-c", "pactl get-default-sink 2>/dev/null || pactl info 2>/dev/null | awk -F': ' '/Default Sink/ {print $2}'"];
        sinkProc.running = false;
        sinkProc.running = true;
    }

    Process {
        id: sinkProc
        property var callback
        stdout: StdioCollector {
            onStreamFinished: {
                var sink = text.trim();
                if (sinkProc.callback)
                    sinkProc.callback(sink !== "" ? sink + ".monitor" : "");
            }
        }
    }

    // ------------------------------------------------------------
    // Notifications
    // ------------------------------------------------------------

    Process {
        id: notifyProc
        function send(title, body) {
            notifyProc.command = ["notify-send", title, body];
            notifyProc.running = false;
            notifyProc.running = true;
        }
    }

    // ------------------------------------------------------------
    // Recording
    // ------------------------------------------------------------

    Process {
        id: killRecordProc
    }
    Process {
        id: killStreamProc
    }

    // Signals both the recorded PID and anything it spawned (kill -SIGINT
    // alone only hits the top-level process; wf-recorder shouldn't normally
    // fork children, but pkill -P covers it if it ever does).
    function killByPidFile(proc, pidFile) {
        proc.command = ["sh", "-c", "PID=$(cat \"$1\" 2>/dev/null); " + "if [ -n \"$PID\" ]; then kill -SIGINT \"$PID\" 2>/dev/null; pkill -SIGINT -P \"$PID\" 2>/dev/null; fi; " + "rm -f \"$1\"", "killByPidFile", pidFile];
        proc.running = false;
        proc.running = true;
    }

    function startRecord(target, isArea) {
        PrivacyMode.capture(true);
        root.withAudioSource(function (audioSource) {
            var encoderOptsStr = root.hasNvidia ? "-p preset=p4 -p tune=hq" : "-p preset=ultrafast";
            var script = ["now=$(date '+%a__%b%d__%H_%M_%S')", "mkdir -p \"$HOME/Videos\"", "outputfile=\"$HOME/Videos/recording_${now}.mkv\"",
                // $6 carries "area" or "output" so one script handles both
                // -g (slurp geometry) and -o (whole monitor) cases.
                "if [ \"$6\" = \"area\" ]; then args=(-g \"$1\"); else args=(-o \"$1\"); fi", "if [ -n \"$2\" ]; then args+=(-a \"$2\"); fi", "args+=(-r \"$3\" -c \"$4\" -x yuv420p " + encoderOptsStr + " -f \"$outputfile\")", "wf-recorder \"${args[@]}\" &", "echo $! > \"$5\"", "wait"].join("\n");

            recordProc.command = ["bash", "-c", script, "record", target, audioSource, String(root.fpsRecord), root.videoCodec, root.recPidFile, isArea ? "area" : "output"];
            recordProc.running = false;
            recordProc.running = true;

            root.recording = true;
            root.recordingOutput = isArea ? "Selected area" : target;
            root.recordingStarted(root.recordingOutput);
            notifyProc.send("Recording", "Started" + (isArea ? " (area)" : " on " + target));
        });
    }

    Process {
        id: recordProc
        onExited: (code, status) => {
            // If we're still marked as recording when this exits, wf-recorder
            // died on its own (bad codec, no such device, crash, etc.)
            // rather than via stopRecord(), which always flips `recording`
            // to false itself before this fires. Previously nothing checked
            // this at all, so the UI kept claiming a recording was active
            // indefinitely after a failed start.
            if (root.recording) {
                console.warn("[ScreenRecorder] wf-recorder exited unexpectedly, code:", code);
                root.recording = false;
                root.recordingOutput = "";
                root.recordingStopped();
                root.actionFailed("recording stopped unexpectedly (exit code " + code + ")");
                notifyProc.send("Recording Error", "wf-recorder exited unexpectedly (code " + code + ").");
            }
        }
    }

    function stopRecord() {
        killByPidFile(killRecordProc, root.recPidFile);

        root.recording = false;
        root.recordingOutput = "";
        root.recordingStopped();
        notifyProc.send("Recording", "Stopped");
        _releasePrivacy();
    }

    // ------------------------------------------------------------
    // GIF recording
    // ------------------------------------------------------------

    Process {
        id: killGifProc
    }

    function startGif(target, isArea) {
        PrivacyMode.capture(true);
        var script = ["now=$(date '+%a__%b%d__%H_%M_%S')", "mkdir -p \"$HOME/Videos\"", "outputfile=\"$HOME/Videos/recording_${now}.gif\"", "if [ \"$3\" = \"area\" ]; then args=(-g \"$1\"); else args=(-o \"$1\"); fi",
            // wf-recorder's -c gif uses ffmpeg's built-in GIF encoder. It's
            // not as good as a proper gifski pipeline, but needs nothing
            // beyond wf-recorder itself. No -a/audio flag at all - GIF
            // can't carry sound.
            "args+=(-r \"$2\" -c gif -f \"$outputfile\")", "wf-recorder \"${args[@]}\" &", "echo $! > \"$4\"", "wait"].join("\n");

        gifProc.command = ["bash", "-c", script, "gif", target, String(root.fpsGif), isArea ? "area" : "output", root.gifPidFile];
        gifProc.running = false;
        gifProc.running = true;

        root.recordingGif = true;
        root.gifOutput = isArea ? "Selected area" : target;
        root.gifStarted(root.gifOutput);
        notifyProc.send("GIF Recording", "Started" + (isArea ? " (area)" : " on " + target));
    }

    Process {
        id: gifProc
        onExited: (code, status) => {
            if (root.recordingGif) {
                console.warn("[ScreenRecorder] gif recording exited unexpectedly, code:", code);
                root.recordingGif = false;
                root.gifOutput = "";
                root.gifStopped();
                root.actionFailed("gif recording stopped unexpectedly (exit code " + code + ")");
                notifyProc.send("GIF Error", "Recording exited unexpectedly (code " + code + ").");
            }
        }
    }

    function stopGif() {
        killByPidFile(killGifProc, root.gifPidFile);

        root.recordingGif = false;
        root.gifOutput = "";
        root.gifStopped();
        notifyProc.send("GIF Recording", "Stopped - converting may take a moment");
        _releasePrivacy();
    }

    // ------------------------------------------------------------
    // Streaming
    // ------------------------------------------------------------

    // Start Stream -> overlay menu -> prepare (token, audio, geometry) -> script
    function startStream(output) {
        overlayMenu.open(output);
    }

    property string _streamTarget: ""

    function launchStream(output) {
        PrivacyMode.capture(true);
        root._streamTarget = output;
        prepProc.command = ["bash", "-c", `
            [ -n "$TWITCH_TOKEN" ] || { echo '{"error":"TWITCH_TOKEN is not set"}'; exit; }
            if [ "$1" = 1 ] && ! hyprctl monitors -j | grep -q '"name": *"OVERLAY"'; then
                hyprctl output create headless OVERLAY >/dev/null; sleep 1
            fi
            sink=$(pactl get-default-sink 2>/dev/null)
            src=$(pactl get-default-source 2>/dev/null)
            printf '{"sink":"%s","source":"%s","monitors":%s}' "\${sink:+$sink.monitor}" "$src" "$(hyprctl monitors -j)"
        `, "prep", root.anyOverlay ? "1" : "0"];
        prepProc.running = false;
        prepProc.running = true;
    }

    function _streamFailed(reason) {
        root.actionFailed(reason);
        notifyProc.send("Stream Error", reason);
        Osd.toggle("LIVE", "FAILED", true, Theme.danger, 4000);
    }

    Process {
        id: prepProc
        stdout: StdioCollector {
            onStreamFinished: {
                let info;
                try {
                    info = JSON.parse(text);
                } catch (e) {
                    root._streamFailed("could not prepare the stream");
                    return;
                }
                if (info.error) {
                    root._streamFailed(info.error);
                    return;
                }
                const m = info.monitors.find(x => x.name === root._streamTarget);
                if (!m || (root.anyOverlay && !info.monitors.some(x => x.name === "OVERLAY"))) {
                    root._streamFailed("monitor not found");
                    return;
                }
                const turned = m.transform % 2 === 1;
                streamProc.environment = {
                    "FPS": String(root.fpsStream),
                    "CODEC": root.videoCodec,
                    // QS_INGEST_URL sends a test stream to a file instead of Twitch.
                    "INGEST_URL": Quickshell.env("QS_INGEST_URL") || "rtmp://" + root.streamServer + ".live-video.net/app"
                };
                streamProc.command = ["bash", Quickshell.shellPath("scripts/qs-stream.sh"), m.name, String(turned ? m.height : m.width), String(turned ? m.width : m.height), root.anyOverlay ? "1" : "0", info.sink, root.includeMicInStream ? info.source : "", root.streamPidFile];
                streamProc.running = false;
                streamProc.running = true;

                root.streaming = true;
                root.streamingOutput = m.name;
                root.streamingStarted(m.name);
                notifyProc.send("Stream", "Started on " + m.name);
            }
        }
    }

    Process {
        id: streamProc
        stderr: SplitParser {
            // The script never prints the key.
            onRead: line => console.warn("[stream]", line)
        }
        onExited: (code, status) => {
            if (root.streaming) {
                root.streaming = false;
                root.streamingOutput = "";
                root.streamingStopped();
                root._streamFailed("stream stopped unexpectedly (exit code " + code + ")");
            }
        }
    }

    // Periscope is an ordinary window; a Hyprland rule sends it to OVERLAY.
    // An instance you opened yourself is left alone.
    Process {
        running: root.streaming && root.overlayController && InputState.controllerSource === "periscope"
        command: ["sh", "-c", 'pgrep -x "$0" >/dev/null || exec "$0" "$@"'].concat(root.periscopeCommand)
    }

    function stopStream() {
        killByPidFile(killStreamProc, root.streamPidFile);

        root.streaming = false;
        root.streamingOutput = "";
        root.streamingStopped();
        notifyProc.send("Stream", "Stopped");
        _releasePrivacy();
    }

    // ------------------------------------------------------------
    // Pre-stream overlay menu
    // ------------------------------------------------------------

    component MenuButton: Rectangle {
        id: mb
        property string label
        property color fill: Theme.buttonBg
        property color ink: Theme.text
        signal triggered
        Layout.fillWidth: true
        Layout.preferredHeight: 36
        radius: 10
        color: fill
        border.width: 1
        border.color: Theme.border
        function grab() {
            ring.forceActiveFocus();
        }
        Text {
            anchors.centerIn: parent
            text: mb.label
            color: mb.ink
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: mb.triggered()
        }
        FocusRing {
            id: ring
            onActivated: mb.triggered()
        }
    }

    PanelWindow {
        id: overlayMenu
        FollowFocus {
            window: overlayMenu
        }
        visible: false
        color: "transparent"
        exclusionMode: ExclusionMode.Normal
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        property string output: ""

        function open(out) {
            output = out;
            visible = true;
            menuFocus.restart();
        }
        function dismiss() {
            visible = false;
        }
        Timer {
            id: menuFocus
            interval: 50
            onTriggered: startBtn.grab()
        }

        MouseArea {
            anchors.fill: parent
            onClicked: overlayMenu.dismiss()
        }

        Rectangle {
            width: 360
            height: menuColumn.implicitHeight + 32
            anchors.centerIn: parent
            radius: 16
            color: Theme.background
            border.width: 2
            border.color: Theme.border
            Keys.onEscapePressed: overlayMenu.dismiss()

            MouseArea {
                anchors.fill: parent
            }

            ColumnLayout {
                id: menuColumn
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    margins: 16
                }
                spacing: 10

                Text {
                    text: "Show overlays on stream?"
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize + 3
                    font.bold: true
                    Layout.alignment: Qt.AlignHCenter
                }
                MenuButton {
                    label: (root.overlayController ? "[x]" : "[ ]") + (InputState.controllerSource === "periscope" ? "  Controller (Periscope)" : "  Controller")
                    onTriggered: root.overlayController = !root.overlayController
                }
                MenuButton {
                    label: (root.overlayKeyboard ? "[x]" : "[ ]") + "  Keyboard"
                    onTriggered: root.overlayKeyboard = !root.overlayKeyboard
                }
                MenuButton {
                    label: (root.overlayMouse ? "[x]" : "[ ]") + "  Mouse"
                    onTriggered: root.overlayMouse = !root.overlayMouse
                }
                MenuButton {
                    label: (root.overlayChat ? "[x]" : "[ ]") + "  Twitch Chat"
                    onTriggered: root.overlayChat = !root.overlayChat
                }
                MenuButton {
                    label: (root.overlayAvatar ? "[x]" : "[ ]") + "  PNGTuber Avatar"
                    onTriggered: root.overlayAvatar = !root.overlayAvatar
                }
                MenuButton {
                    label: root.micMuted ? "Mic: MUTED" : "Mic: live"
                    ink: root.micMuted ? Theme.danger : Theme.success
                    onTriggered: if (root.audio)
                        root.audio.micToggle()
                }
                RowLayout {
                    spacing: 10
                    MenuButton {
                        label: "Cancel"
                        onTriggered: overlayMenu.dismiss()
                    }
                    MenuButton {
                        id: startBtn
                        label: "Start Stream"
                        fill: Theme.danger
                        ink: Theme.background
                        onTriggered: {
                            overlayMenu.dismiss();
                            root.launchStream(overlayMenu.output);
                        }
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------
    // NEW FUNCTION: Action Picker (Root scope - required for IPC)
    // ------------------------------------------------------------

    function showActionPicker() {
        actionPicker.open();
    }

    // ------------------------------------------------------------
    // Monitor picker overlay (original)
    // ------------------------------------------------------------

    PanelWindow {
        id: monitorPicker
        FollowFocus {
            window: monitorPicker
        }
        visible: false
        color: "transparent"
        exclusionMode: ExclusionMode.Normal
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        property var monitorNames: []

        onVisibleChanged: if (visible)
            monitorFocus.restart()
        Timer {
            id: monitorFocus
            interval: 50
            onTriggered: monitorCard.forceActiveFocus()
        }

        function open(monitors) {
            monitorPicker.monitorNames = monitors.map(function (m) {
                return m.name;
            });
            monitorPicker.visible = true;
        }

        function pick(name) {
            monitorPicker.visible = false;
            root.runPendingAction(name, false);
        }

        function dismiss() {
            monitorPicker.visible = false;
            root._pendingAction = null;
        }

        MouseArea {
            anchors.fill: parent
            z: -1
            onClicked: monitorPicker.dismiss()
        }

        Rectangle {
            id: monitorCard
            activeFocusOnTab: true
            Keys.onEscapePressed: monitorPicker.dismiss()
            width: 320
            height: Math.min(420, 130 + monitorPicker.monitorNames.length * 46)
            anchors.centerIn: parent
            radius: 16
            color: root.cal0
            border.width: 2
            border.color: root.cal3

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 10

                Text {
                    text: "Select display"
                    color: root.cal6
                    font.family: root.fontFamily
                    font.pixelSize: root.fontSize + 4
                    font.bold: true
                }

                ListView {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    spacing: 6
                    model: monitorPicker.monitorNames

                    delegate: Rectangle {
                        width: ListView.view.width
                        height: 40
                        radius: 10
                        color: root.cal2
                        border.width: 1
                        border.color: root.cal3

                        Text {
                            anchors.centerIn: parent
                            text: modelData
                            color: root.cal6
                            font.family: root.fontFamily
                            font.pixelSize: root.fontSize
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true
                            onEntered: parent.border.color = root.cal14
                            onExited: parent.border.color = root.cal3
                            onClicked: monitorPicker.pick(modelData)
                        }
                        FocusRing {
                            onActivated: monitorPicker.pick(modelData)
                        }
                    }
                }

                Rectangle {
                    Layout.preferredWidth: 100
                    Layout.preferredHeight: 28
                    Layout.alignment: Qt.AlignHCenter
                    radius: 14
                    color: root.cal2
                    border.width: 2
                    border.color: root.cal3

                    Text {
                        anchors.centerIn: parent
                        text: "Cancel"
                        color: root.cal6
                        font.family: root.fontFamily
                        font.pixelSize: root.fontSize - 1
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        hoverEnabled: true
                        onClicked: monitorPicker.dismiss()
                    }
                    FocusRing {
                        onActivated: monitorPicker.dismiss()
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------
    // NEW: Action Picker overlay (Record vs Stream selection)
    // ------------------------------------------------------------

    PanelWindow {
        id: actionPicker
        FollowFocus {
            window: actionPicker
        }
        visible: false
        color: "transparent"
        exclusionMode: ExclusionMode.Normal
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.OnDemand
        anchors {
            top: true
            bottom: true
            left: true
            right: true
        }

        function open() {
            actionPicker.visible = true;
            pickerFocus.restart();
        }

        function dismiss() {
            actionPicker.visible = false;
        }

        // Applies to Record and GIF. Streaming stays full-output only.
        Timer {
            id: pickerFocus
            interval: 50
            onTriggered: pickerCard.forceActiveFocus()
        }

        property bool useArea: false

        MouseArea {
            anchors.fill: parent
            z: -1
            onClicked: actionPicker.dismiss()
        }

        Rectangle {
            id: pickerCard
            activeFocusOnTab: true
            Keys.onEscapePressed: actionPicker.dismiss()
            width: 320
            height: 344
            anchors.centerIn: parent
            radius: 16
            color: root.cal0
            border.width: 2
            border.color: root.cal3

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 16
                spacing: 12

                Text {
                    text: "Screen Action"
                    color: root.cal6
                    font.family: root.fontFamily
                    font.pixelSize: root.fontSize + 4
                    font.bold: true
                    Layout.alignment: Qt.AlignHCenter
                    Layout.bottomMargin: 4
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    radius: 10
                    color: actionPicker.useArea ? root.cal14 : root.cal2
                    border.width: 1
                    border.color: root.cal3

                    Text {
                        anchors.centerIn: parent
                        text: actionPicker.useArea ? " Selecting area on start" : " Full screen (tap to select an area)"
                        color: actionPicker.useArea ? root.cal6 : root.cal6
                        font.family: root.fontFamily
                        font.pixelSize: root.fontSize - 1
                        font.bold: actionPicker.useArea
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        hoverEnabled: true
                        onClicked: actionPicker.useArea = !actionPicker.useArea
                        onEntered: {
                            parent.color = Theme.buttonHoverBg;
                            parent.border.color = root.cal14;
                        }
                        onExited: {
                            parent.color = Theme.buttonBg;
                            parent.border.color = root.cal3;
                        }
                    }
                    FocusRing {
                        onActivated: actionPicker.useArea = !actionPicker.useArea
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 12

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 40
                        radius: 10
                        color: root.cal2
                        border.width: 1
                        border.color: root.cal3

                        // red = privacy on, hollow ring = mic muted
                        Rectangle {
                            width: 10
                            height: 10
                            radius: 5
                            x: 10
                            anchors.verticalCenter: parent.verticalCenter
                            color: root.micMuted ? "transparent" : (PrivacyMode.active ? Theme.danger : Theme.success)
                            border.width: 2
                            border.color: PrivacyMode.active ? Theme.danger : Theme.success
                        }

                        Text {
                            anchors.centerIn: parent
                            text: root.recording ? " Stop Record" : " Start Record"
                            color: root.recording ? root.cal8 : root.cal6
                            font.family: root.fontFamily
                            font.pixelSize: root.fontSize
                            font.bold: true
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true
                            onClicked: {
                                var useArea = actionPicker.useArea;
                                actionPicker.dismiss();
                                root.toggleRecord(useArea);
                            }
                            onEntered: {
                                parent.color = Theme.buttonHoverBg;
                                parent.border.color = root.cal14;
                            }
                            onExited: {
                                parent.color = Theme.buttonBg;
                                parent.border.color = root.cal3;
                            }
                        }
                        FocusRing {
                            onActivated: {
                                var useArea = actionPicker.useArea;
                                actionPicker.dismiss();
                                root.toggleRecord(useArea);
                            }
                        }
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 40
                        radius: 10
                        color: root.cal2
                        border.width: 1
                        border.color: root.cal3

                        Text {
                            anchors.centerIn: parent
                            text: root.streaming ? " Stop Stream" : "  Start Stream"
                            color: root.streaming ? root.cal8 : root.cal6
                            font.family: root.fontFamily
                            font.pixelSize: root.fontSize
                            font.bold: true
                        }

                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true
                            onClicked: {
                                actionPicker.dismiss();
                                root.toggleStream();
                            }
                            onEntered: {
                                parent.color = Theme.buttonHoverBg;
                                parent.border.color = root.cal14;
                            }
                            onExited: {
                                parent.color = Theme.buttonBg;
                                parent.border.color = root.cal3;
                            }
                        }
                        FocusRing {
                            onActivated: {
                                actionPicker.dismiss();
                                root.toggleStream();
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 40
                    radius: 10
                    color: root.cal2
                    border.width: 1
                    border.color: root.cal3

                    Text {
                        anchors.centerIn: parent
                        text: root.recordingGif ? " Stop GIF" : " Start GIF"
                        color: root.recordingGif ? root.cal8 : root.cal6
                        font.family: root.fontFamily
                        font.pixelSize: root.fontSize
                        font.bold: true
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        hoverEnabled: true
                        onClicked: {
                            var useArea = actionPicker.useArea;
                            actionPicker.dismiss();
                            root.toggleGif(useArea);
                        }
                        onEntered: {
                            parent.color = Theme.buttonHoverBg;
                            parent.border.color = root.cal14;
                        }
                        onExited: {
                            parent.color = Theme.buttonBg;
                            parent.border.color = root.cal3;
                        }
                    }
                    FocusRing {
                        onActivated: {
                            var useArea = actionPicker.useArea;
                            actionPicker.dismiss();
                            root.toggleGif(useArea);
                        }
                    }
                }

                RowLayout {
                    spacing: 12
                    MenuButton {
                        label: root.micMuted ? "Mic: muted" : "Mic: live"
                        ink: root.micMuted ? Theme.danger : Theme.text
                        onTriggered: if (root.audio)
                            root.audio.micToggle()
                    }
                    MenuButton {
                        label: PrivacyMode.active ? "● Privacy: on" : "○ Privacy: off"
                        ink: PrivacyMode.active ? Theme.danger : Theme.text
                        onTriggered: PrivacyMode.toggle()
                    }
                }

                // Subtle status info
                Text {
                    Layout.fillWidth: true
                    text: {
                        if (root.recording)
                            return " Currently recording";
                        if (root.streaming)
                            return " Currently streaming";
                        if (root.recordingGif)
                            return " Currently recording GIF";
                        return " No active session";
                    }
                    color: root.cal10
                    font.pixelSize: root.fontSize - 1
                    horizontalAlignment: Text.AlignHCenter
                }

                Rectangle {
                    Layout.preferredWidth: 100
                    Layout.preferredHeight: 28
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: 4
                    radius: 14
                    color: root.cal2
                    border.width: 2
                    border.color: root.cal3

                    Text {
                        anchors.centerIn: parent
                        text: "Cancel"
                        color: root.cal6
                        font.family: root.fontFamily
                        font.pixelSize: root.fontSize - 1
                    }

                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        hoverEnabled: true
                        onClicked: actionPicker.dismiss()
                        onEntered: {
                            parent.color = Theme.buttonHoverBg;
                            parent.border.color = Theme.hoverBorder;
                        }
                        onExited: {
                            parent.color = Theme.buttonBg;
                            parent.border.color = Theme.border;
                        }
                    }
                    FocusRing {
                        onActivated: actionPicker.dismiss()
                    }
                }
            }
        }
    }
}
