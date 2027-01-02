#!/usr/bin/env python3
"""Read evdev keyboard, mouse and gamepads; print one JSON line per change.

Events only ever go to stdout. Nothing is written to a file or log.
Only the key codes passed with --keys are reported.
"""
import argparse, fcntl, glob, json, os, select, struct, sys, time

EVENT = struct.Struct("llHHi")
EV_SYN, EV_KEY, EV_REL, EV_ABS = 0, 1, 2, 3
SYN_DROPPED = 3
REL_X, REL_Y, REL_HWHEEL, REL_WHEEL = 0, 1, 6, 8
ABS_X, ABS_Y, ABS_Z, ABS_RX, ABS_RY, ABS_RZ = 0, 1, 2, 3, 4, 5
ABS_GAS, ABS_BRAKE, ABS_HAT0X, ABS_HAT0Y = 9, 10, 16, 17
BTN_LEFT, BTN_SOUTH, KEY_A, KEY_SPACE = 0x110, 0x130, 30, 57


def ioc_read(nr, size):
    return (2 << 30) | (size << 16) | (ord("E") << 8) | nr


def ioctl(fd, nr, size):
    buf = bytearray(size)
    fcntl.ioctl(fd, ioc_read(nr, size), buf)
    return bytes(buf)


def bits(raw):
    return {i * 8 + b for i, byte in enumerate(raw) for b in range(8) if byte >> b & 1}


def pad_buttons(vendor, swap_xy=False):
    """Map by physical position onto the Switch skin (bottom button = B)."""
    # Xbox-style drivers (and Steam's virtual pad) report 0x133/0x134 the other
    # way round from hid-nintendo and hid-playstation.
    xbox = vendor not in (0x057E, 0x054C)
    if swap_xy:
        xbox = not xbox
    return {0x130: "b", 0x131: "a",
            0x133: "y" if xbox else "x", 0x134: "x" if xbox else "y",
            0x136: "l", 0x137: "r", 0x138: "zl", 0x139: "zr",
            0x13A: "minus", 0x13B: "plus", 0x13D: "ls", 0x13E: "rs",
            0x220: "up", 0x221: "down", 0x222: "left", 0x223: "right"}


class Device:
    def __init__(self, kinds, keys, absinfo, vendor=0, swap_xy=False):
        self.kinds, self.keys, self.absinfo = kinds, keys, absinfo  # code -> (min, max)
        self.down = set()
        self.abs = {}
        self.map = pad_buttons(vendor, swap_xy)
        self.dx = self.dy = self.wheel = 0

    def event(self, etype, code, value):
        if etype == EV_KEY:
            wanted = ("keyboard" in self.kinds and code in self.keys and code < 0x100) \
                or ("mouse" in self.kinds and 0x110 <= code <= 0x117) \
                or ("gamepad" in self.kinds and code in self.map)
            if wanted:
                if value:
                    self.down.add(code)
                else:
                    self.down.discard(code)
        elif etype == EV_ABS and "gamepad" in self.kinds:
            self.abs[code] = value
        elif etype == EV_REL and "mouse" in self.kinds:
            if code == REL_X:
                self.dx += value
            elif code == REL_Y:
                self.dy += value
            elif code == REL_WHEEL:
                self.wheel += value

    def norm(self, code):
        """Axis as 0..1 of its reported range, or None if the device lacks it."""
        if code not in self.absinfo or code not in self.abs:
            return None
        lo, hi = self.absinfo[code]
        return (self.abs[code] - lo) / (hi - lo) if hi > lo else None

    def stick(self, cx, cy, dz):
        x, y = self.norm(cx), self.norm(cy)
        x = 0 if x is None else x * 2 - 1
        y = 0 if y is None else y * 2 - 1
        m = (x * x + y * y) ** 0.5
        if m <= dz:
            return [0, 0]
        k = min(1, (m - dz) / (1 - dz)) / m     # movement starts from zero
        return [round(x * k, 3), round(y * k, 3)]

    def pad(self, dz):
        btn = {self.map[c] for c in self.down if c in self.map}
        if ABS_RX in self.absinfo:
            right, triggers = (ABS_RX, ABS_RY), (ABS_Z, ABS_RZ)
        else:
            right, triggers = (ABS_Z, ABS_RZ), (ABS_BRAKE, ABS_GAS)
        for code, name in zip(triggers, ("zl", "zr")):
            v = self.norm(code)
            if v is not None and v > 0.25:
                btn.add(name)
        for code, neg, pos in ((ABS_HAT0X, "left", "right"), (ABS_HAT0Y, "up", "down")):
            if self.abs.get(code, 0) < 0:
                btn.add(neg)
            elif self.abs.get(code, 0) > 0:
                btn.add(pos)
        return btn, self.stick(ABS_X, ABS_Y, dz), self.stick(*right, dz)


def snapshot(devices, dz):
    keys, buttons, ls, rs = set(), set(), [0, 0], [0, 0]
    for d in devices:
        if "gamepad" in d.kinds:
            b, l, r = d.pad(dz)
            buttons |= b
            # With several pads, whichever is pushed furthest wins.
            ls = max(ls, l, key=lambda v: abs(v[0]) + abs(v[1]))
            rs = max(rs, r, key=lambda v: abs(v[0]) + abs(v[1]))
        keys |= {c for c in d.down if c not in d.map}
    return ({"t": "keys", "down": sorted(keys)},
            {"t": "pad", "src": "pc", "buttons": sorted(buttons), "ls": ls, "rs": rs})


def hyprlock_running():
    for pid in os.listdir("/proc"):
        if pid.isdigit():
            try:
                with open(f"/proc/{pid}/comm") as f:
                    if f.read().strip() == "hyprlock":
                        return True
            except OSError:
                pass
    return False


class Lock:
    def __init__(self):
        self.state, self.checked = False, 0.0

    def __call__(self):
        now = time.monotonic()
        if now - self.checked >= 0.1:
            self.checked, self.state = now, hyprlock_running()
        return self.state


def open_device(path, want, keys, swap_xy, include_virtual=False):
    fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
    try:
        ev = bits(ioctl(fd, 0x20, 4))
        kb = bits(ioctl(fd, 0x21, 96)) if EV_KEY in ev else set()
        rel = bits(ioctl(fd, 0x22, 2)) if EV_REL in ev else set()
        ab = bits(ioctl(fd, 0x23, 8)) if EV_ABS in ev else set()
        kinds = set()
        if {KEY_A, KEY_SPACE} <= kb:
            kinds.add("keyboard")
        if BTN_LEFT in kb and REL_X in rel:
            kinds.add("mouse")
        if BTN_SOUTH in kb and ABS_X in ab:
            kinds.add("gamepad")
        # espanso, Sunshine and similar inject through virtual keyboards and mice.
        # Bluetooth devices are under /virtual/misc/uhid and are not matched.
        real = os.path.realpath("/sys/class/input/" + os.path.basename(path))
        if "/devices/virtual/input/" in real and not include_virtual:
            kinds -= {"keyboard", "mouse"}
        kinds &= want
        if not kinds:
            os.close(fd)
            return None
        absinfo, values = {}, {}
        for code in ab:
            value, lo, hi = struct.unpack("6i", ioctl(fd, 0x40 + code, 24))[:3]
            absinfo[code], values[code] = (lo, hi), value
        vendor = struct.unpack("4H", ioctl(fd, 0x02, 8))[1]
        dev = Device(kinds, keys, absinfo, vendor, swap_xy)
        dev.abs = values
        resync(fd, dev)
        return fd, dev
    except OSError:
        os.close(fd)
        raise


def resync(fd, dev):
    """Rebuild held keys, at open and after the kernel drops events."""
    dev.down.clear()
    for code in bits(ioctl(fd, 0x18, 96)):
        dev.event(EV_KEY, code, 1)
    for code in dev.absinfo:
        dev.event(EV_ABS, code, struct.unpack("6i", ioctl(fd, 0x40 + code, 24))[0])


def emit(obj):
    print(json.dumps(obj, separators=(",", ":")), flush=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--kinds", default="gamepad", help="keyboard,mouse,gamepad")
    ap.add_argument("--keys", default="", help="comma separated evdev key codes to report")
    ap.add_argument("--deadzone", type=float, default=0.08)
    ap.add_argument("--swap-xy", action="store_true")
    ap.add_argument("--include-virtual", action="store_true")
    a = ap.parse_args()
    want = set(a.kinds.split(","))
    keys = {int(k) for k in a.keys.split(",") if k}
    devices = {}  # path -> (fd, Device)
    warned, last = set(), [None, None]
    skipped, locked = {}, Lock()
    parent, next_scan, next_tick = os.getppid(), 0, 0

    def drop(path):
        os.close(devices.pop(path)[0])

    pending = False

    def publish():
        nonlocal next_tick, pending
        now = time.monotonic()
        due = now >= next_tick
        devs = [d for _, d in devices.values()]
        keystate, pad = snapshot(devs, a.deadzone)
        if "keyboard" in want and locked():
            keystate["down"] = [c for c in keystate["down"] if c >= 0x100]
        pending = False
        if want & {"keyboard", "mouse"} and keystate != last[0]:
            emit(keystate)
            last[0] = keystate
        if "gamepad" in want and pad != last[1]:
            if due or last[1] is None or pad["buttons"] != last[1]["buttons"]:
                emit(pad)
                last[1] = pad
                next_tick = now + 1 / 60
            else:
                pending = True
        dx, dy, wheel = (sum(getattr(d, n) for d in devs) for n in ("dx", "dy", "wheel"))
        if wheel or ((dx or dy) and due):
            emit({"t": "mouse", "dx": dx, "dy": dy, "wheel": wheel})
            for d in devs:
                d.dx = d.dy = d.wheel = 0
            next_tick = now + 1 / 60
        elif dx or dy:
            pending = True

    while os.getppid() == parent:
        now = time.monotonic()
        if now >= next_scan:
            next_scan = now + 1
            paths = set(glob.glob("/dev/input/event*"))
            for path in set(devices) - paths:
                drop(path)
            warned &= paths
            for path in paths - set(devices):
                try:
                    st = os.stat(path)
                    identity = (st.st_ino, st.st_ctime_ns)   # new on replug or ACL change
                    if skipped.get(path) == identity:
                        continue
                    found = open_device(path, want, keys, a.swap_xy, a.include_virtual)
                    if found:
                        devices[path] = found
                    else:
                        skipped[path] = identity
                except PermissionError:
                    if path not in warned:
                        warned.add(path)
                        print(f"input-events: no permission for {path}", file=sys.stderr, flush=True)
                except OSError:
                    pass  # vanished or still being set up; retried next scan
        by_fd = {fd: path for path, (fd, _) in devices.items()}
        timeout = max(0, next_tick - time.monotonic()) if pending else 0.1
        ready = select.select(list(by_fd), [], [], timeout)[0]
        for fd in ready:
            path = by_fd[fd]
            dev = devices[path][1]
            try:
                data = os.read(fd, EVENT.size * 64)
                for off in range(0, len(data) - EVENT.size + 1, EVENT.size):
                    _, _, etype, code, value = EVENT.unpack_from(data, off)
                    if etype == EV_SYN and code == SYN_DROPPED:
                        resync(fd, dev)
                    elif etype == EV_SYN:
                        publish()       # so a tap shorter than one tick is not lost
                    else:
                        dev.event(etype, code, value)
            except BlockingIOError:
                pass
            except OSError:
                drop(path)  # unplugged: its state disappears from the next snapshot
        publish()


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError):
        pass
