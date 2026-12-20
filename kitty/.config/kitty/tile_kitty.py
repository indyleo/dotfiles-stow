#!/usr/bin/env python3
"""
tile_kitty.py — master/stack auto-tiling for kitty via remote control.

Requires:
  allow_remote_control yes

Commands:
  new        create first stack split or add a stack pane, then rebalance
  rebalance  re-apply tall layout + master width + stack equalization
  swap       swap the focused pane with the master pane
  focus      toggle focus between master and first stack pane
  close      close the focused pane, then rebalance
  pick [id]  focus a pane by id; kitty has no native letter overlay picker
"""

import json
import math
import subprocess
import sys

MASTER_PERCENT = 55
MAX_STACK = 12
MIN_STACK_WIDTH = 21
MIN_STACK_HEIGHT = 2


def run_kitty(*args):
    proc = subprocess.run(
        ["kitty", "@", *map(str, args)],
        text=True,
        capture_output=True,
    )
    if proc.returncode != 0:
        raise RuntimeError(proc.stderr.strip() or proc.stdout.strip() or "kitty @ failed")
    return proc.stdout


def get_ls():
    return json.loads(run_kitty("ls"))


def win_id(w):
    return w.get("id", w.get("window_id"))


def win_cols(w):
    return int(w.get("columns", w.get("width", 0)) or 0)


def win_lines(w):
    return int(w.get("lines", w.get("height", 0)) or 0)


def win_left(w):
    return int(w.get("left", 0) or 0)


def win_top(w):
    return int(w.get("top", 0) or 0)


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
    if not windows:
        return None, []

    ordered = sorted(windows, key=lambda w: (win_left(w), win_top(w)))
    master = ordered[0]
    stack = ordered[1:]
    stack.sort(key=lambda w: (win_top(w), win_left(w)))
    return master, stack


def kitty_resize(win, axis, delta):
    if abs(delta) < 1:
        return
    run_kitty(
        "resize-window",
        "--match", f"id:{win_id(win)}",
        "--axis", axis,
        "--increment", str(delta),
    )


def enforce_master_width(master, stack):
    if not master or not stack:
        return

    mw = win_cols(master)
    sw = max((win_cols(w) for w in stack), default=0)
    if sw <= 0:
        return

    total = mw + sw + 1
    desired = int(total * MASTER_PERCENT / 100)
    desired = max(20, min(desired, total - MIN_STACK_WIDTH))
    kitty_resize(master, "horizontal", desired - mw)


def equalize_stack(stack):
    if len(stack) < 2:
        return

    top = min(win_top(w) for w in stack)
    bottom = max(win_top(w) + win_lines(w) for w in stack)
    total = bottom - top
    if total <= 0:
        return

    n = len(stack)
    base = total // n
    extra = total % n
    if base < MIN_STACK_HEIGHT:
        return

    cursor = top
    for i, w in enumerate(stack[:-1]):
        h = base + (1 if i < extra else 0)
        desired_bottom = cursor + h
        current_bottom = win_top(w) + win_lines(w)
        kitty_resize(w, "vertical", desired_bottom - current_bottom)
        cursor = desired_bottom + 1


def rebalance_from(data=None):
    _osw, tab, _active = active_context(data)

    # Let kitty's tall layout do the structural equalization.
    try:
        run_kitty("goto-layout", "tall")
    except RuntimeError:
        pass

    _osw, tab, _active = active_context()
    master, stack = split_master_stack(tab_windows(tab))
    if not master:
        return

    enforce_master_width(master, stack)
    equalize_stack(stack)


def cmd_new():
    _osw, tab, _active = active_context()
    wins = tab_windows(tab)

    if len(wins) - 1 >= MAX_STACK:
        print(f"tile_kitty: max stack size reached ({MAX_STACK})", file=sys.stderr)
        return 1

    if len(wins) == 1:
        run_kitty("new-window", "--location", "vsplit")
    else:
        _master, stack = split_master_stack(wins)
        anchor = stack[-1] if stack else _active
        run_kitty("focus-window", "--match", f"id:{win_id(anchor)}")
        run_kitty("new-window", "--location", "bottom")

    rebalance_from()
    return 0


def cmd_rebalance():
    rebalance_from()
    return 0


def cmd_swap():
    _osw, tab, active = active_context()
    master, stack = split_master_stack(tab_windows(tab))

    if not master or not stack:
        return 0

    active_id = win_id(active)
    master_id = win_id(master)

    if active_id == master_id:
        return 0

    try:
        run_kitty(
            "swap-window",
            "--match", f"id:{active_id}",
            "--with", f"id:{master_id}",
        )
    except RuntimeError as e:
        print(f"tile_kitty: swap-window unavailable: {e}", file=sys.stderr)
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

    run_kitty("focus-window", "--match", f"id:{win_id(target)}")
    return 0


def cmd_close():
    _osw, _tab, active = active_context()
    run_kitty("close-window", "--match", f"id:{win_id(active)}")
    rebalance_from()
    return 0


def cmd_pick(args):
    if not args:
        print(
            "tile_kitty: kitty remote control has no letter-overlay window picker; "
            "pass an id: tile_kitty.py pick <window-id>",
            file=sys.stderr,
        )
        return 2

    run_kitty("focus-window", "--match", f"id:{args[0]}")
    return 0


def main(argv):
    if len(argv) < 2:
        print("usage: tile_kitty.py {new|rebalance|swap|focus|close|pick <id>}", file=sys.stderr)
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
