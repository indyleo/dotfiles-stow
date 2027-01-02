#!/usr/bin/env python3
"""Read controller state from the Periscope sysmodule; print one JSON line per change."""
import argparse, json, os, socket, sys, time

NAMES = ["a", "b", "x", "y", "ls", "rs", "l", "r", "zl", "zr", "plus", "minus",
         "left", "up", "right", "down"]
NEUTRAL = {"t": "pad", "src": "switch", "buttons": [], "ls": [0, 0], "rs": [0, 0]}


def stick(s, dz):
    # Switch range is +-32767 with up positive; the overlay wants down positive.
    x, y = s["x"] / 32767, -s["y"] / 32767
    m = (x * x + y * y) ** 0.5
    if m <= dz:
        return [0, 0]
    k = min(1, (m - dz) / (1 - dz)) / m
    return [round(x * k, 3), round(y * k, 3)]


def convert(msg, player, dz):
    for p in msg:
        if p.get("id") == player and p.get("c", 1):
            return {"t": "pad", "src": "switch",
                    "buttons": [n for i, n in enumerate(NAMES) if p["bs"] & (1 << i)],
                    "ls": stick(p["ls"], dz), "rs": stick(p["rs"], dz)}
    return NEUTRAL


def request(sock):
    sock.sendall(b"1")
    buf = b""
    while not buf.rstrip(b"\0").endswith(b"]"):
        data = sock.recv(1024)
        if not data or len(buf) > 4096:
            raise OSError("connection closed or bad reply")
        buf += data
    return json.loads(buf.rstrip(b"\0"))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("host")
    ap.add_argument("--port", type=int, default=2579)
    ap.add_argument("--player", type=int, default=0)
    ap.add_argument("--deadzone", type=float, default=0.08)
    ap.add_argument("--delay", type=int, default=0, help="ms, to match capture latency")
    a = ap.parse_args()
    parent = os.getppid()
    last, queue, complained = None, [], False

    def emit(state):
        print(json.dumps(state, separators=(",", ":")), flush=True)

    while os.getppid() == parent:
        try:
            with socket.create_connection((a.host, a.port), timeout=5) as s:
                s.settimeout(2)
                complained = False
                print("switch-input: connected", file=sys.stderr, flush=True)
                while os.getppid() == parent:
                    start = time.monotonic()
                    state = convert(request(s), a.player, a.deadzone)
                    queue.append((start + a.delay / 1000, state))
                    while queue and queue[0][0] <= time.monotonic():
                        _, due = queue.pop(0)
                        if due != last:
                            emit(due)
                            last = due
                    time.sleep(max(0, 1 / 60 - (time.monotonic() - start)))
        except (OSError, ValueError, KeyError, TypeError) as e:
            if not complained:      # once, then retry quietly
                print(f"switch-input: {e}; retrying", file=sys.stderr, flush=True)
                complained = True
            queue.clear()
            if last != NEUTRAL:
                emit(NEUTRAL)
                last = NEUTRAL
            time.sleep(2)


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError):
        pass
