import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Wayland

// Browse/control overlay for WallPaper.qml.
// Grid: h j k l / arrows move, Return applies, x blacklists.
PanelWindow {
    id: root

    property bool active: false
    property var wall: null
    readonly property var modes: ["pictures", "videos", "wallpaper-engine", "life-wallpaper"]

    visible: active
    FollowFocus {
        window: root
    }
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

    onVisibleChanged: if (visible && wall) {
        wall.refreshDirs();
        if (wall.candidates.length === 0)
            wall.random();
        focusTimer.restart();
    }
    Timer {
        id: focusTimer
        interval: 50
        onTriggered: grid.forceActiveFocus()
    }

    component Chip: Rectangle {
        id: chip
        property string label
        property bool on: false
        signal triggered
        implicitWidth: chipText.implicitWidth + 20
        implicitHeight: 28
        radius: 14
        color: on ? Theme.accent : Theme.buttonBg
        Text {
            id: chipText
            anchors.centerIn: parent
            text: chip.label
            color: chip.on ? Theme.background : Theme.text
            font.family: Theme.fontFamily
            font.pixelSize: Theme.fontSize - 1
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: chip.triggered()
        }
        FocusRing {
            onActivated: chip.triggered()
        }
    }

    MouseArea {
        anchors.fill: parent
        onClicked: root.active = false
    }

    Rectangle {
        width: 860
        height: 640
        anchors.centerIn: parent
        radius: 16
        color: Theme.background
        border.width: 2
        border.color: Theme.border
        Keys.onEscapePressed: root.active = false

        MouseArea {
            anchors.fill: parent
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 10

            Flow {
                Layout.fillWidth: true
                spacing: 6
                Repeater {
                    model: root.modes
                    Chip {
                        required property string modelData
                        label: modelData
                        on: !!root.wall && root.wall.wallpaperMode === modelData
                        onTriggered: root.wall.wallpaperMode = modelData
                    }
                }
            }
            Flow {
                Layout.fillWidth: true
                spacing: 6
                Repeater {
                    model: root.wall ? root.wall.subDirs : []
                    Chip {
                        required property string modelData
                        label: modelData === "" ? "(base)" : modelData
                        on: root.wall.subDir === modelData
                        onTriggered: root.wall.subDir = modelData
                    }
                }
            }
            RowLayout {
                spacing: 8
                Chip {
                    label: "Previous"
                    onTriggered: root.wall.prev()
                }
                Chip {
                    label: "Random"
                    onTriggered: root.wall.random()
                }
                Chip {
                    label: root.wall && root.wall.paused ? "Resume timer" : "Pause timer"
                    on: !!root.wall && root.wall.paused
                    onTriggered: root.wall.paused = !root.wall.paused
                }
                Chip {
                    label: "Close"
                    onTriggered: root.active = false
                }
            }

            GridView {
                id: grid
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                activeFocusOnTab: true
                keyNavigationEnabled: false
                cellWidth: Math.floor(width / 4)
                cellHeight: 130
                model: root.wall && root.wall.wallpaperMode !== "life-wallpaper" ? root.wall.candidates : []
                readonly property int columns: 4

                function select(i) {
                    currentIndex = Math.max(0, Math.min(count - 1, i));
                    positionViewAtIndex(currentIndex, GridView.Contain);
                }

                Keys.onPressed: e => {
                    switch (e.key) {
                    case Qt.Key_H:
                    case Qt.Key_Left:
                        select(currentIndex - 1);
                        break;
                    case Qt.Key_L:
                    case Qt.Key_Right:
                        select(currentIndex + 1);
                        break;
                    case Qt.Key_K:
                    case Qt.Key_Up:
                        select(currentIndex - columns);
                        break;
                    case Qt.Key_J:
                    case Qt.Key_Down:
                        select(currentIndex + columns);
                        break;
                    case Qt.Key_Return:
                    case Qt.Key_Enter:
                        if (currentItem)
                            root.wall.choose(currentItem.modelData);
                        break;
                    case Qt.Key_X:
                    case Qt.Key_Delete:
                        if (currentItem)
                            root.wall.toggleBlacklist(currentItem.modelData);
                        break;
                    default:
                        return;
                    }
                    e.accepted = true;
                }

                delegate: Item {
                    id: cell
                    required property string modelData
                    required property int index
                    readonly property bool banned: root.wall.blacklist.indexOf(modelData) !== -1
                    readonly property bool still: /\.(jpe?g|png|webp|gif)$/i.test(modelData)
                    width: grid.cellWidth
                    height: grid.cellHeight

                    Rectangle {
                        anchors.fill: parent
                        anchors.margins: 4
                        radius: 8
                        color: Theme.surface
                        border.width: cell.GridView.isCurrentItem ? 3 : 1
                        border.color: cell.GridView.isCurrentItem ? (grid.activeFocus ? Theme.accent : Theme.textMuted) : Theme.border
                        opacity: cell.banned ? 0.3 : 1

                        Image {
                            anchors.fill: parent
                            anchors.margins: 3
                            visible: cell.still
                            source: cell.still ? "file://" + cell.modelData : ""
                            sourceSize.width: 260
                            asynchronous: true
                            fillMode: Image.PreserveAspectCrop
                        }
                        Text {
                            anchors.centerIn: parent
                            visible: !cell.still
                            width: parent.width - 12
                            text: cell.modelData.split("/").pop()
                            color: Theme.text
                            elide: Text.ElideMiddle
                            horizontalAlignment: Text.AlignHCenter
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                        }
                        MouseArea {
                            anchors.fill: parent
                            acceptedButtons: Qt.LeftButton | Qt.RightButton
                            cursorShape: Qt.PointingHandCursor
                            onClicked: m => {
                                grid.select(cell.index);
                                if (m.button === Qt.RightButton)
                                    root.wall.toggleBlacklist(cell.modelData);
                                else
                                    root.wall.choose(cell.modelData);
                            }
                        }
                    }
                }
            }
            Text {
                text: "Enter apply · x / right-click blacklist · Esc close"
                color: Theme.textMuted
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize - 2
            }
        }
    }
}
