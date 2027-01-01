import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import QtQuick.Layouts

PanelWindow {
    id: root

    property bool active: false
    visible: active

    readonly property string cacheDir: Quickshell.env("HOME") + "/.cache/quickshell-emoticon"
    readonly property string customFile: cacheDir + "/custom.txt"

    property string searchText: ""
    property string category: "all"
    readonly property var categories: ["all", "love", "happy", "sad", "angry", "lenny", "shrug", "sleepy", "misc"]
    property var customItems: []

    // [category, name, text]
    readonly property var builtin: [
        ["love", "heart eyes", "♥‿♥"], ["love", "hug", "(づ｡◕‿‿◕｡)づ"], ["love", "kiss", "(˘³˘)♥"],
        ["love", "adore", "(◕‿◕)♡"], ["love", "love you", "(っ˘з(˘⌣˘ )"], ["love", "sparkle love", "(ღ˘⌣˘ღ)"],
        ["happy", "smile", "(◕‿◕)"], ["happy", "joy", "ヽ(•‿•)ノ"], ["happy", "cheer", "٩(◕‿◕)۶"],
        ["happy", "sparkles", "(ﾉ◕ヮ◕)ﾉ*:･ﾟ✧"], ["happy", "content", "(￣▽￣)"], ["happy", "bear", "ʕ•ᴥ•ʔ"],
        ["sad", "crying", "(T_T)"], ["sad", "sob", "(╥﹏╥)"], ["sad", "down", "(◞‸◟)"],
        ["sad", "teary", "(っ˘̩╭╮˘̩)っ"], ["sad", "oh no", "(ﾉД`)"],
        ["angry", "table flip", "(╯°□°）╯︵ ┻━┻"], ["angry", "double flip", "┻━┻ ︵ヽ(`Д´)ﾉ︵ ┻━┻"],
        ["angry", "glare", "ಠ_ಠ"], ["angry", "mad", "(ಠ益ಠ)"], ["angry", "fight", "(ง'̀-'́)ง"],
        ["angry", "put it back", "┬─┬ノ( º _ ºノ)"],
        ["lenny", "lenny", "( ͡° ͜ʖ ͡°)"], ["lenny", "wink lenny", "( ͡~ ͜ʖ ͡°)"], ["lenny", "smug lenny", "( ͡ᵔ ͜ʖ ͡ᵔ )"],
        ["lenny", "side lenny", "( ͠° ͟ʖ ͡°)"], ["lenny", "lenny army", "( ͡°( ͡° ͜ʖ( ͡° ͜ʖ ͡°)ʖ ͡°) ͡°)"],
        ["shrug", "shrug", "¯\\_(ツ)_/¯"], ["shrug", "lenny shrug", "¯\\_( ͡° ͜ʖ ͡°)_/¯"], ["shrug", "dunno", "┐(￣ヘ￣)┌"],
        ["shrug", "whatever", "╮(╯_╰)╭"],
        ["sleepy", "sleeping", "(－_－) zzZ"], ["sleepy", "drowsy", "(￣o￣) . z Z"], ["sleepy", "bed", "(∪｡∪)｡｡｡zzz"],
        ["misc", "disapprove", "(¬_¬)"], ["misc", "deal with it", "(•_•) ( •_•)>⌐■-■ (⌐■_■)"], ["misc", "cool", "(⌐■_■)"],
        ["misc", "run", "ε=ε=┌( >_<)┘"], ["misc", "magic", "(∩｀-´)⊃━☆ﾟ.*･｡ﾟ"], ["misc", "cat", "(=^･ω･^=)"],
        ["misc", "surprised", "(⊙_⊙)"]
    ]

    readonly property var filtered: {
        const q = searchText.trim().toLowerCase();
        const all = builtin.map(e => ({ category: e[0], name: e[1], text: e[2] })).concat(customItems);
        return all.filter(e => (category === "all" || e.category === category)
            && (q === "" || e.name.toLowerCase().includes(q) || e.category.includes(q) || e.text.toLowerCase().includes(q)));
    }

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

    function parseCustom(content) {
        root.customItems = content.split("\n").filter(l => l.trim() !== "" && l[0] !== "#").map(l => {
            const p = l.split("\t");
            return {
                text: p[0],
                name: p[1] || "custom",
                category: (p[2] || "misc").trim().toLowerCase()
            };
        });
    }

    Process {
        running: true
        command: ["sh", "-c", "mkdir -p \"$1\" && touch \"$2\"", "init", root.cacheDir, root.customFile]
        onExited: customView.reload()
    }
    FileView {
        id: customView
        path: root.customFile
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root.parseCustom(text())
    }

    Process {
        id: copyProc
        onExited: code => {
            if (code === 0)
                root.active = false;
        }
    }
    function copy(item) {
        if (!item)
            return;
        copyProc.command = ["wl-copy", "--", item.text];
        copyProc.running = false;
        copyProc.running = true;
    }

    onVisibleChanged: if (visible) {
        searchInput.text = "";
        category = "all";
        list.currentIndex = 0;
        focusTimer.restart();
    }
    Timer {
        id: focusTimer
        interval: 50
        onTriggered: searchInput.forceActiveFocus()
    }

    Rectangle {
        width: 480
        height: 600
        anchors.centerIn: parent
        radius: 16
        color: Theme.background
        border.width: 2
        border.color: Theme.border

        Keys.onEscapePressed: root.active = false

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 12

            Text {
                text: "Emoticon Picker"
                color: Theme.text
                font.family: Theme.fontFamily
                font.pixelSize: Theme.fontSize + 4
                font.bold: true
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 36
                radius: 10
                color: Theme.surfaceAlt
                border.width: 2
                border.color: searchInput.activeFocus ? Theme.focusBorder : Theme.border

                TextInput {
                    id: searchInput
                    anchors.fill: parent
                    anchors.margins: 10
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                    verticalAlignment: TextInput.AlignVCenter
                    activeFocusOnTab: true
                    clip: true
                    onTextChanged: {
                        root.searchText = text;
                        list.currentIndex = 0;
                    }
                    Keys.onUpPressed: list.move(-1)
                    Keys.onDownPressed: list.move(1)
                    Keys.onReturnPressed: root.copy(root.filtered[list.currentIndex])
                    Keys.onEnterPressed: root.copy(root.filtered[list.currentIndex])
                    Keys.onPressed: e => {
                        if (!(e.modifiers & Qt.ControlModifier))
                            return;
                        if (e.key === Qt.Key_J)
                            list.move(1);
                        else if (e.key === Qt.Key_K)
                            list.move(-1);
                        else
                            return;
                        e.accepted = true;
                    }
                }
            }

            Flow {
                Layout.fillWidth: true
                spacing: 6
                Repeater {
                    model: root.categories
                    Rectangle {
                        id: chip
                        required property string modelData
                        width: chipText.implicitWidth + 20
                        height: 26
                        radius: 13
                        color: root.category === modelData ? Theme.accent : Theme.buttonBg
                        function pick() {
                            root.category = modelData;
                            list.currentIndex = 0;
                        }
                        Text {
                            id: chipText
                            anchors.centerIn: parent
                            text: chip.modelData
                            color: root.category === chip.modelData ? Theme.background : Theme.text
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: chip.pick()
                        }
                        FocusRing {
                            onActivated: chip.pick()
                        }
                    }
                }
            }

            NavList {
                id: list
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                spacing: 6
                model: root.filtered
                onActivated: i => root.copy(root.filtered[i])

                delegate: Rectangle {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property bool current: ListView.isCurrentItem
                    width: ListView.view.width
                    height: 40
                    radius: 10
                    color: current ? Theme.surfaceAlt : "transparent"
                    border.width: 1
                    border.color: current ? Theme.accent : Theme.border

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 10
                        Text {
                            text: row.modelData.text
                            color: Theme.text
                            font.pixelSize: Theme.fontSize + 2
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                        }
                        Text {
                            text: row.modelData.name
                            color: Theme.textMuted
                            font.family: Theme.fontFamily
                            font.pixelSize: Theme.fontSize - 2
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        hoverEnabled: true
                        onEntered: list.currentIndex = row.index
                        onClicked: root.copy(row.modelData)
                    }
                }
            }

            Rectangle {
                Layout.preferredWidth: 120
                Layout.preferredHeight: 30
                Layout.alignment: Qt.AlignHCenter
                radius: 15
                color: Theme.buttonBg
                border.width: 2
                border.color: Theme.border
                Text {
                    anchors.centerIn: parent
                    text: "Close"
                    color: Theme.text
                    font.family: Theme.fontFamily
                    font.pixelSize: Theme.fontSize
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.active = false
                }
                FocusRing {
                    onActivated: root.active = false
                }
            }
        }
    }
}
