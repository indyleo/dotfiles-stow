# Input overlay

Controller, keyboard and mouse elements for the stream or a real monitor.

## Install
Back up both config folders first. Unzip to `~/input-overlay`, then:

1. `cd ~/input-overlay && cp -r scripts assets *.qml input-overlay.json INPUT-OVERLAY.md ~/.config/quickshell/`
2. Apply the edits only if each dry run passes:
   - `cd ~/.config/quickshell && patch -p1 --dry-run < ~/input-overlay/quickshell.patch && patch -p1 < ~/input-overlay/quickshell.patch`
   - `cd ~/.config/hypr && patch -p1 --dry-run < ~/input-overlay/hypr.patch && patch -p1 < ~/input-overlay/hypr.patch`
3. Permissions: you are already in the `input` group, so nothing to change. That group lets every
   program running as you read every input device, passwords included.

## Test in this order
1. Switch, with Periscope closed: `python3 scripts/switch-input.py 192.168.40.203`
   Press buttons and move both sticks. Up on a stick should give a negative second number.
2. PC controller: `python3 scripts/input-events.py --kinds gamepad`. Unplug and replug it.
3. Keyboard and mouse: `python3 scripts/input-events.py --kinds keyboard,mouse --keys 17,30,31,32`
4. Run test 3 again, lock with `hyprlock`, type, and unlock. No key codes should appear while locked.
5. `qs ipc call inputoverlay preview controller DP-1`, then the other elements, then `OVERLAY`.
6. Stream menu without going live. Restart the shell with a file as the ingest, start a stream from
   the menu, stop it, and play the file:
   `rm -f /tmp/stream-test.flv; pkill -x qs; QS_INGEST_URL=/tmp/stream-test.flv qs`
   Check chat, avatar, Privacy Mode and the lock screen, and that normal recording still works.
   Afterwards restart `qs` without the variable, or your next stream goes to the file.

## Commands
| Command | Effect |
|---|---|
| `qs ipc call inputoverlay preview all OVERLAY` | Preview without streaming (creates OVERLAY) |
| `qs ipc call inputoverlay preview controller DP-1` | Click-through on a real monitor |
| `qs ipc call inputoverlay stop` | End previews |
| `qs ipc call inputoverlay hide` / `show` | Hide or restore everything |
| `SUPER+SHIFT+I` | Hide or show everything |
| `SUPER+CTRL+I` | Numpad on or off (with the keyboard) |

## Configuration (`input-overlay.json`, reloads on save)
- `controllerSource`: `auto` (last pad touched), `switch`, `pc`, or `periscope` (old behaviour).
- `switchAddr`, `switchPlayer` (0 = player 1), `switchDelayMs` (delay to match your capture).
- `includeVirtual`: also read virtual keyboards and mice (needed with keyd or kanata).
- `deadzone`: 0 to 1. `swapXY`: set true if X and Y light the wrong way round on a PC pad.
- Per element: `enabled`, `scale`. Positions are automatic: controller, numpad, keyboard, mouse.
- `row`: `bottom` and `gap` in pixels, `avatarRight` is the avatar's right edge.
- Layouts and key codes: `InputLayouts.qml`.

PC pads light the skin by position: the bottom face button lights B.

## Troubleshooting
- Switch shows nothing: close Periscope (the sysmodule serves one viewer), check the IP, run test 1.
- `no permission for /dev/input/...`: the group change has not taken effect. Log in again.
- Nothing visible: run `qs log` and look for `[input]` or `[InputState]`.
- Double presses from a PC pad under Steam: Steam adds a virtual pad; both are merged.

## Removing Periscope (after you are happy)
- `ScreenRecorder.qml`: delete `periscopeCommand` and the `Process` that runs it.
- `modules/rules.lua`: delete the `periscope-overlay` window rule.
- `modules/keybinds.lua`: delete the `SUPER + CTRL + P` bind.
