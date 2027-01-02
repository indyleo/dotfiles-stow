pragma Singleton
import QtQuick
import Quickshell

// Layout data only. Edit this to change what is drawn; input detection reads
// nothing from here except which key codes to report.
Singleton {
    // Keys are [label, evdev code, width, height] in key units. A null label is a gap.
    readonly property int keyUnit: 48
    readonly property var keyboardRows: [
        { y: 0, keys: [["Esc",1], [null,0,1], ["F1",59], ["F2",60], ["F3",61], ["F4",62], [null,0,0.5],
            ["F5",63], ["F6",64], ["F7",65], ["F8",66], [null,0,0.5], ["F9",67], ["F10",68], ["F11",87], ["F12",88],
            [null,0,0.25], ["Prt",99], ["ScrL",70], ["Paus",119]] },
        { y: 1.25, keys: [["`",41], ["1",2], ["2",3], ["3",4], ["4",5], ["5",6], ["6",7], ["7",8], ["8",9], ["9",10],
            ["0",11], ["-",12], ["=",13], ["Bksp",14,2], [null,0,0.25], ["Ins",110], ["Home",102], ["PgUp",104]] },
        { y: 2.25, keys: [["Tab",15,1.5], ["Q",16], ["W",17], ["E",18], ["R",19], ["T",20], ["Y",21], ["U",22],
            ["I",23], ["O",24], ["P",25], ["[",26], ["]",27], ["\\",43,1.5], [null,0,0.25], ["Del",111], ["End",107], ["PgDn",109]] },
        { y: 3.25, keys: [["Caps",58,1.75], ["A",30], ["S",31], ["D",32], ["F",33], ["G",34], ["H",35], ["J",36],
            ["K",37], ["L",38], [";",39], ["'",40], ["Enter",28,2.25]] },
        { y: 4.25, keys: [["Shift",42,2.25], ["Z",44], ["X",45], ["C",46], ["V",47], ["B",48], ["N",49], ["M",50],
            [",",51], [".",52], ["/",53], ["Shift",54,2.75], [null,0,1.25], ["\u2191",103]] },
        { y: 5.25, keys: [["Ctrl",29,1.25], ["Super",125,1.25], ["Alt",56,1.25], ["Space",57,6.25], ["Alt",100,1.25],
            ["Super",126,1.25], ["Menu",127,1.25], ["Ctrl",97,1.25], [null,0,0.25], ["\u2190",105], ["\u2193",108], ["\u2192",106]] }
    ]
    readonly property var numpadRows: [
        { y: 0, keys: [["Num",69], ["/",98], ["*",55], ["-",74]] },
        { y: 1, keys: [["7",71], ["8",72], ["9",73], ["+",78,1,2]] },
        { y: 2, keys: [["4",75], ["5",76], ["6",77]] },
        { y: 3, keys: [["1",79], ["2",80], ["3",81], ["Ent",96,1,2]] },
        { y: 4, keys: [["0",82,2], [".",83]] }
    ]
    function place(rows) {
        const out = [];
        for (const row of rows) {
            let x = 0;
            for (const k of row.keys) {
                const w = k[2] || 1;
                if (k[0] !== null)
                    out.push({ l: k[0], c: k[1], x: x, y: row.y, w: w, h: k[3] || 1 });
                x += w;
            }
        }
        return out;
    }
    readonly property var keyboard: place(keyboardRows)
    readonly property var numpad: place(numpadRows)
    readonly property var keyCodes: keyboard.concat(numpad).map(k => k.c)
    readonly property size keyboardSize: Qt.size(18.25 * keyUnit, 6.25 * keyUnit)
    readonly property size numpadSize: Qt.size(4 * keyUnit, 5 * keyUnit)

    readonly property size mouseSize: Qt.size(150, 240)

    function sizeOf(name) {
        if (name === "keyboard")
            return keyboardSize;
        if (name === "numpad")
            return numpadSize;
        if (name === "mouse")
            return mouseSize;
        return Qt.size(controllerWidth, Math.ceil(skinSize.height * controllerWidth / skinSize.width));
    }

    // Controller: pixel positions in the skin's own 1280x926 space (from skin.toml).
    readonly property string skin: "assets/skins/switch-pro-classic/"
    readonly property size skinSize: Qt.size(1280, 926)
    readonly property int controllerWidth: 420
    readonly property var stickButtons: [
        { n: "ls", img: "lsrs", x: 201, y: 217 }, { n: "rs", img: "lsrs", x: 717, y: 392 }
    ]
    readonly property var buttons: [
        { n: "a", img: "a", x: 1026, y: 254 }, { n: "b", img: "b", x: 935, y: 335 },
        { n: "x", img: "x", x: 935, y: 165 }, { n: "y", img: "y", x: 840, y: 254 },
        { n: "plus", img: "plus", x: 775, y: 187 }, { n: "minus", img: "minus", x: 458, y: 187 },
        { n: "zl", img: "zl", x: 155, y: 67 }, { n: "zr", img: "zr", x: 1042, y: 67 },
        { n: "l", img: "l", x: 142, y: 56 }, { n: "r", img: "r", x: 850, y: 56 },
        { n: "up", img: "dpad", x: 429, y: 400 }, { n: "down", img: "dpad", x: 429, y: 523 },
        { n: "left", img: "dpad", x: 365, y: 462 }, { n: "right", img: "dpad", x: 492, y: 462 }
    ]
    readonly property var sticks: [
        { n: "ls", x: 219, y: 235, range: 36 }, { n: "rs", x: 735, y: 410, range: 36 }
    ]
}
