pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io

// Caps / Num / Scroll lock from /sys/class/leds. sysfs sends no inotify
// events for LED brightness, so one long-lived bash loop polls it and only
// prints on change.
Singleton {
    id: root

    property bool capsLockOn: false
    property bool numLockOn: false
    property bool scrollLockOn: false

    signal toggled(bool on)
    signal numToggled(bool on)
    signal scrollToggled(bool on)

    Process {
        id: watcher
        running: true
        command: ["bash", "-c", `
            shopt -s nullglob
            exec {tick}<> <(:)
            last=
            while :; do
                out=
                for k in capslock numlock scrolllock; do
                    s=-1
                    for f in /sys/class/leds/*::$k/brightness; do
                        read -r v < "$f" 2>/dev/null || continue
                        (( s < 0 )) && s=0
                        (( v > 0 )) && s=1
                    done
                    out+="$s "
                done
                [[ $out != "$last" ]] && { echo "$out"; last=$out; }
                read -r -t 0.2 -u "$tick"
            done`]
        stdout: SplitParser {
            property bool seeded: false
            onRead: line => {
                const s = line.trim().split(" ").map(Number);
                const caps = s[0] === 1, num = s[1] === 1, scroll = s[2] === 1;
                const fire = seeded;
                seeded = true;
                // -1 means there is no such LED: never announce it.
                if (s[0] >= 0 && caps !== root.capsLockOn) {
                    root.capsLockOn = caps;
                    if (fire)
                        root.toggled(caps);
                }
                if (s[1] >= 0 && num !== root.numLockOn) {
                    root.numLockOn = num;
                    if (fire)
                        root.numToggled(num);
                }
                if (s[2] >= 0 && scroll !== root.scrollLockOn) {
                    root.scrollLockOn = scroll;
                    if (fire)
                        root.scrollToggled(scroll);
                }
            }
        }
    }
}
