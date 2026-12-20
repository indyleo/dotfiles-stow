#!/usr/bin/env python3
"""
tile_kitty.py - master/stack auto-tiling for kitty via remote control.

Requires:
  allow_remote_control yes
  enabled_layouts that includes `tall` (see kitty.conf)

How it works: kitty's `tall` layout already is master/stack (first window =
master on the left, the rest stacked on the right with equal heights).
`kitty @ ls` lists windows in layout order and exposes no geometry, so this
script relies on that order and on layout actions, not on pixel/cell maths.

Commands:
  new        append a window to the bottom of the stack, then rebalance
  rebalance  re-apply tall layout, master width and equal stack sizes
  swap       swap the focused window with the master window
  focus      toggle focus between master and first stack window
  close      close the focused window, then rebalance
  pick [id]  focus a window by id; kitty has no native letter overlay picker
"""

import json
import subprocess
import sys

MASTER_PERCENT = 55
MAX_STACK = 12


def run_kitty(*args):
    proc = subprocess.run(
        ["kitty", "@", *map(str, args)],
        text=True,
        capture_output=True,
    )
    if proc.returncode != 0:
        raise RuntimeError(
            proc.stderr.strip() or proc.stdout.strip() or "kitty @ failed"
        )
    return proc.stdout


def run_action(action):
    """Run a kitty keyboard action (e.g. 'move_window_to_top') on the
    currently active window/tab."""
    return run_kitty("action", *action.split())


def get_ls():
    return json.loads(run_kitty("ls"))


def win_id(w):
    return w.get("id", w.get("window_id"))


def active_context(data=None):
    data = data or get_ls()
    os_windows = data if isinstance(data, list) else data.get("os_windows", [])

    chosen_os = None
    for osw in os_windows:
        if osw.get("is_focused"):
            chosen_os = osw
            break
    if chosen_os is None and os_windows:
        chosen_os = os_windows[0]
    if not chosen_os:
        raise RuntimeError("no kitty OS window")

    tabs = chosen_os.get("tabs", [])
    tab = None
    for t in tabs:
        if t.get("is_active"):
            tab = t
            break
    if tab is None and tabs:
        tab = tabs[0]
    if not tab:
        raise RuntimeError("no kitty tab")

    windows = tab.get("windows", [])
    active = None
    for w in windows:
        if w.get("is_focused") or w.get("is_active"):
            active = w
            break
    if active is None and windows:
        active = windows[0]
    if not active:
        raise RuntimeError("no kitty window")

    return chosen_os, tab, active


def tab_windows(tab):
    return list(tab.get("windows", []))


def split_master_stack(windows):
    """`kitty @ ls` lists a tab's windows in layout order; in the tall
    layout the first one is the master and the rest are the stack."""
    if not windows:
        return None, []
    return windows[0], list(windows[1:])


def focus_window(wid):
    run_kitty("focus-window", "--match", f"id:{wid}")


def window_order():
    _osw, tab, _active = active_context()
    return [win_id(w) for w in tab_windows(tab)]


def move_to_index(wid, target):
    """Move window `wid` to position `target` in the layout order using
    move_window_forward/backward. Self-corrects if the direction naming is
    the opposite of what is assumed, and gives up if the layout won't move."""
    focus_window(wid)
    forward, backward = "move_window_forward", "move_window_backward"
    for _ in range(MAX_STACK + 2):
        idx = window_order().index(wid)
        if idx == target:
            return
        step = forward if idx < target else backward
        run_action(step)
        new_idx = window_order().index(wid)
        if new_idx == idx:
            return
        if (new_idx > idx) != (step == forward):
            forward, backward = backward, forward


def rebalance_from():
    # Make sure the tall layout is active.
    try:
        run_kitty("goto-layout", "tall")
    except RuntimeError:
        pass

    # Drop manual resizes, then set the master width. Both are best effort:
    # an older kitty may lack one of them.
    for args in (
        ("resize-window", "--axis", "reset"),
        ("action", "layout_action", "bias", MASTER_PERCENT),
    ):
        try:
            run_kitty(*args)
        except RuntimeError:
            pass


def cmd_new():
    _osw, tab, active = active_context()
    wins = tab_windows(tab)

    if len(wins) - 1 >= MAX_STACK:
        print(f"tile_kitty: max stack size reached ({MAX_STACK})", file=sys.stderr)
        return 1

    # Ensure `tall` first so `--location=last` appends to the bottom of the
    # stack (or creates the first stack window when only the master exists).
    try:
        run_kitty("goto-layout", "tall")
    except RuntimeError:
        pass

    run_kitty(
        "launch",
        "--type=window",
        "--location=last",
        "--cwd=current",
        "--match",
        f"id:{win_id(active)}",
    )

    rebalance_from()
    return 0


def cmd_rebalance():
    rebalance_from()
    return 0


def cmd_swap():
    _osw, tab, active = active_context()
    wins = tab_windows(tab)
    master, stack = split_master_stack(wins)

    if not master or not stack:
        return 0

    active_id = win_id(active)
    master_id = win_id(master)

    if active_id == master_id:
        return 0

    slot = [win_id(w) for w in wins].index(active_id)

    try:
        # Active window becomes master; the old master lands at index 1 ...
        focus_window(active_id)
        run_action("move_window_to_top")
        # ... so move it into the slot the active window came from.
        if slot > 1:
            move_to_index(master_id, slot)
        focus_window(active_id)
    except RuntimeError as e:
        print(f"tile_kitty: swap failed: {e}", file=sys.stderr)
        return 1

    rebalance_from()
    return 0


def cmd_focus():
    _osw, tab, active = active_context()
    master, stack = split_master_stack(tab_windows(tab))

    if not master or not stack:
        return 0

    if win_id(active) == win_id(master):
        target = stack[0]
    else:
        target = master

    focus_window(win_id(target))
    return 0


def cmd_close():
    _osw, _tab, active = active_context()
    run_kitty("close-window", "--match", f"id:{win_id(active)}")
    try:
        rebalance_from()
    except RuntimeError:
        pass  # that was the last window; nothing left to balance
    return 0


def cmd_pick(args):
    if not args:
        print(
            "tile_kitty: kitty remote control has no letter-overlay window picker; "
            "pass an id: tile_kitty.py pick <window-id>",
            file=sys.stderr,
        )
        return 2

    focus_window(args[0])
    return 0


def main(argv):
    if len(argv) < 2:
        print(
            "usage: tile_kitty.py {new|rebalance|swap|focus|close|pick <id>}",
            file=sys.stderr,
        )
        return 2

    cmd = argv[1]

    try:
        if cmd == "new":
            return cmd_new()
        if cmd == "rebalance":
            return cmd_rebalance()
        if cmd == "swap":
            return cmd_swap()
        if cmd == "focus":
            return cmd_focus()
        if cmd == "close":
            return cmd_close()
        if cmd == "pick":
            return cmd_pick(argv[2:])
    except RuntimeError as e:
        print(f"tile_kitty: {e}", file=sys.stderr)
        return 1

    print(f"unknown command: {cmd}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
