import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import Quickshell.Services.Pipewire
import QtQuick.Layouts

PanelWindow {
    id: root
    property bool active: false
    visible: active

    // Colors/font sourced from the central Theme singleton (Theme.qml)
    property string fontFamily: Theme.fontFamily
    property int fontSize: Theme.fontSize
    readonly property color cal0: Theme.cal0
    readonly property color cal2: Theme.cal2
    readonly property color cal3: Theme.cal3
    readonly property color cal6: Theme.cal6
    readonly property color cal14: Theme.cal14

    FollowFocus {
        window: root
    }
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

    // Track every stream node unconditionally first - deliberately not
    // gated on n.audio/n.properties being already truthy. Those become
    // valid only once a node is bound via PwObjectTracker, and the old
    // version built the tracker's object list FROM the filtered
    // playback/recording lists, which themselves filtered on n.audio -
    // a circular dependency that could leave freshly-appearing playback
    // streams permanently unclassified (never enough to get tracked, so
    // .audio never populates, so they never pass the filter).
    readonly property var allStreamNodes: Pipewire.nodes.values.filter(function (n) {
        return n.isStream;
    })
    readonly property var allSinkNodes: Pipewire.nodes.values.filter(function (n) {
        return !n.isStream && n.isSink;
    })
    readonly property var allSourceNodes: Pipewire.nodes.values.filter(function (n) {
        return !n.isStream && !n.isSink;
    })

    PwObjectTracker {
        objects: root.allStreamNodes.concat(root.allSinkNodes).concat(root.allSourceNodes)
    }

    // media.class is PipeWire's own authoritative direction string
    // ("Stream/Output/Audio" for playback, "Stream/Input/Audio" for
    // recording) - more reliable than guessing how the isSink heuristic
    // maps onto stream nodes specifically, which turned out to be
    // backwards in practice (every playback stream was landing in
    // "recording" and the playback list stayed empty). isSink is kept
    // only as a fallback for the rare node that's missing media.class.
    function isPlaybackStream(n) {
        var mc = (n.properties && n.properties["media.class"]) || "";
        if (mc.indexOf("Output") !== -1)
            return true;
        if (mc.indexOf("Input") !== -1)
            return false;
        return n.isSink;
    }

    readonly property var playbackStreams: root.allStreamNodes.filter(function (n) {
        return n.audio && root.isPlaybackStream(n);
    })
    readonly property var recordingStreams: root.allStreamNodes.filter(function (n) {
        return n.audio && !root.isPlaybackStream(n);
    })

    readonly property var sinks: root.allSinkNodes.filter(function (n) {
        return n.audio;
    })
    readonly property var sources: root.allSourceNodes.filter(function (n) {
        return n.audio;
    })

    function appLabel(node) {
        var props = node.properties || {};
        return props["application.name"] || node.description || node.nickname || node.name;
    }

    function deviceLabel(node) {
        return node.description || node.nickname || node.name;
    }

    // Quickshell's Pipewire binding doesn't expose stream rerouting
    // directly, so this falls back to pactl (which understands the same
    // pipewire graph via pipewire-pulse) for exactly this one operation.
    // Everything else here (volume, mute) is done through the native
    // property writes above, no subprocess involved.
    signal requestSwitcher

    Process {
        id: moveProc
    }

    function moveStream(node, targetDevice, kind) {
        var verb = kind === "sink" ? "move-sink-input" : "move-source-output";
        moveProc.command = ["pactl", verb, String(node.id), targetDevice.name];
        moveProc.running = false;
        moveProc.running = true;
    }

    Rectangle {

        Keys.onEscapePressed: root.active = false

        activeFocusOnTab: true

        Component.onCompleted: forceActiveFocus()

        onVisibleChanged: if (visible)

            Qt.callLater(forceActiveFocus)
        width: 640
        height: 560
        anchors.centerIn: parent
        radius: 16
        color: cal0
        border.width: 2
        border.color: cal3

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 12

            RowLayout {
                Layout.fillWidth: true
                Text {
                    text: "Application Volume"
                    color: cal6
                    font.family: root.fontFamily
                    font.pixelSize: root.fontSize + 4
                    font.bold: true
                }
                Item {
                    Layout.fillWidth: true
                }
                Rectangle {
                    id: devicesBtn
                    Layout.preferredWidth: devicesText.implicitWidth + 24
                    Layout.preferredHeight: 30
                    radius: 15
                    color: cal2
                    border.width: 1
                    border.color: cal3
                    Text {
                        id: devicesText
                        anchors.centerIn: parent
                        text: "\uf2db  Devices"
                        color: cal6
                        font.family: root.fontFamily
                        font.pixelSize: root.fontSize - 1
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        hoverEnabled: true
                        onEntered: {
                            devicesBtn.color = cal3;
                            devicesBtn.border.color = cal14;
                        }
                        onExited: {
                            devicesBtn.color = cal2;
                            devicesBtn.border.color = cal3;
                        }
                        onClicked: {
                            root.active = false;
                            root.requestSwitcher();
                        }
                    }
                    FocusRing {
                        onActivated: {
                            root.active = false;
                            root.requestSwitcher();
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 16

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 6
                    Text {
                        text: "Playback"
                        color: cal14
                        font.family: root.fontFamily
                        font.pixelSize: root.fontSize + 2
                    }
                    NavList {
                        adjustable: true
                        // j/k pick · h/l volume · m mute · Return: move-to-device menu
                        onActivated: i => {
                            if (currentItem)
                                currentItem.toggleDevices();
                        }
                        onToggled: i => {
                            const a = root.playbackStreams[i].audio;
                            if (a)
                                a.muted = !a.muted;
                        }
                        onAdjust: (i, d) => {
                            const a = root.playbackStreams[i].audio;
                            if (a)
                                a.volume = Math.max(0, Math.min(1.5, a.volume + d * 0.05));
                        }
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 6
                        model: root.playbackStreams
                        delegate: streamDelegate
                        property string kind: "sink"

                        Text {
                            visible: parent.count === 0
                            anchors.centerIn: parent
                            text: "Nothing playing audio right now"
                            color: cal3
                            font.family: root.fontFamily
                            font.pixelSize: root.fontSize
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 6
                    Text {
                        text: "Recording"
                        color: cal14
                        font.family: root.fontFamily
                        font.pixelSize: root.fontSize + 2
                    }
                    NavList {
                        adjustable: true
                        // j/k pick · h/l volume · m mute · Return: move-to-device menu
                        onActivated: i => {
                            if (currentItem)
                                currentItem.toggleDevices();
                        }
                        onToggled: i => {
                            const a = root.recordingStreams[i].audio;
                            if (a)
                                a.muted = !a.muted;
                        }
                        onAdjust: (i, d) => {
                            const a = root.recordingStreams[i].audio;
                            if (a)
                                a.volume = Math.max(0, Math.min(1.5, a.volume + d * 0.05));
                        }
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        clip: true
                        spacing: 6
                        model: root.recordingStreams
                        delegate: streamDelegate
                        property string kind: "source"

                        Text {
                            visible: parent.count === 0
                            anchors.centerIn: parent
                            text: "Nothing recording audio right now"
                            color: cal3
                            font.family: root.fontFamily
                            font.pixelSize: root.fontSize
                        }
                    }
                }
            }

            Rectangle {
                id: closeBtn
                Layout.preferredWidth: 120
                Layout.preferredHeight: 30
                Layout.alignment: Qt.AlignHCenter
                radius: 15
                color: cal2
                border.width: 2
                border.color: cal3
                Text {
                    anchors.centerIn: parent
                    text: "Close"
                    color: cal6
                    font.family: root.fontFamily
                    font.pixelSize: root.fontSize
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    hoverEnabled: true
                    onEntered: {
                        closeBtn.color = cal3;
                        closeBtn.border.color = cal6;
                    }
                    onExited: {
                        closeBtn.color = cal2;
                        closeBtn.border.color = cal3;
                    }
                    onClicked: root.active = false
                }
                FocusRing {
                    onActivated: root.active = false
                }
            }
        }
    }

    Component {
        id: streamDelegate
        Rectangle {
            id: streamRow
            required property var modelData
            // ListView.view.kind carries which list ("sink" for playback,
            // "source" for recording) this delegate belongs to, since a
            // shared Component doesn't otherwise know which ListView it's in.
            readonly property string kind: ListView.view.kind
            property bool deviceMenuOpen: false
            function toggleDevices() {
                deviceMenuOpen = !deviceMenuOpen;
                if (deviceMenuOpen)
                    Qt.callLater(deviceList.forceActiveFocus);
            }
            readonly property bool hasAudioData: modelData.audio != null && isFinite(modelData.audio.volume)
            readonly property real safeVolume: hasAudioData ? modelData.audio.volume : 0
            readonly property bool safeMuted: modelData.audio != null ? !!modelData.audio.muted : false

            width: ListView.view.width
            height: deviceMenuOpen ? 128 : 68
            radius: 10
            color: cal2
            border.width: 1
            border.color: ListView.isCurrentItem && ListView.view.activeFocus ? Theme.text : cal3
            clip: true

            Behavior on height {
                NumberAnimation {
                    duration: 100
                }
            }

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 4

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Text {
                        Layout.fillWidth: true
                        text: root.appLabel(streamRow.modelData)
                        color: cal6
                        font.family: root.fontFamily
                        font.pixelSize: root.fontSize
                        elide: Text.ElideRight
                    }
                    Text {
                        // "Move to another device" toggle
                        text: "\uf1de"
                        color: streamRow.deviceMenuOpen ? cal14 : cal3
                        font.family: root.fontFamily
                        font.pixelSize: root.fontSize
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -6
                            cursorShape: Qt.PointingHandCursor
                            onClicked: streamRow.deviceMenuOpen = !streamRow.deviceMenuOpen
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8
                    Text {
                        text: streamRow.safeMuted ? "\uf6a9" : "\uf028"
                        color: streamRow.safeMuted ? cal3 : cal6
                        font.family: root.fontFamily
                        font.pixelSize: root.fontSize
                        MouseArea {
                            anchors.fill: parent
                            anchors.margins: -6
                            cursorShape: Qt.PointingHandCursor
                            enabled: streamRow.modelData.audio != null
                            onClicked: streamRow.modelData.audio.muted = !streamRow.modelData.audio.muted
                        }
                    }
                    VolumeSlider {
                        Layout.fillWidth: true
                        value: streamRow.safeVolume
                        muted: streamRow.safeMuted
                        maxValue: 1.5
                        onMuteRequested: {
                            if (streamRow.modelData.audio != null)
                                streamRow.modelData.audio.muted = !streamRow.modelData.audio.muted;
                        }
                        onMoved: v => {
                            if (streamRow.modelData.audio != null)
                                streamRow.modelData.audio.volume = v;
                        }
                    }
                    Text {
                        Layout.preferredWidth: 36
                        text: streamRow.hasAudioData ? Math.round(streamRow.safeVolume * 100) + "%" : "--"
                        color: cal6
                        font.family: root.fontFamily
                        font.pixelSize: root.fontSize - 2
                    }
                }

                NavList {
                    id: deviceList
                    adjustable: true
                    onAdjust: (i, d) => move(d)
                    onActivated: i => {
                        root.moveStream(streamRow.modelData, model[i], streamRow.kind);
                        streamRow.deviceMenuOpen = false;
                    }
                    visible: streamRow.deviceMenuOpen
                    Layout.fillWidth: true
                    Layout.preferredHeight: 52
                    clip: true
                    orientation: ListView.Horizontal
                    spacing: 6
                    model: streamRow.kind === "sink" ? root.sinks : root.sources

                    delegate: Rectangle {
                        id: deviceOption
                        required property var modelData
                        width: 140
                        height: 44
                        radius: 8
                        color: cal0
                        border.width: 1
                        border.color: ListView.isCurrentItem && ListView.view.activeFocus ? cal14 : cal3
                        Text {
                            anchors.fill: parent
                            anchors.margins: 6
                            text: root.deviceLabel(deviceOption.modelData)
                            color: cal6
                            font.family: root.fontFamily
                            font.pixelSize: root.fontSize - 2
                            wrapMode: Text.WordWrap
                            elide: Text.ElideRight
                            verticalAlignment: Text.AlignVCenter
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            hoverEnabled: true
                            onEntered: parent.border.color = cal14
                            onExited: parent.border.color = cal3
                            onClicked: {
                                root.moveStream(streamRow.modelData, deviceOption.modelData, streamRow.kind);
                                streamRow.deviceMenuOpen = false;
                            }
                        }
                    }
                }
            }
        }
    }
}
