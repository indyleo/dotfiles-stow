#!/usr/bin/env python3
"""Print the default mic's level (0..1) about 20 times a second."""
import array, math, signal, subprocess, sys

rec = subprocess.Popen(
    ["parec", "--device=@DEFAULT_SOURCE@", "--format=s16le", "--rate=8000",
     "--channels=1", "--latency-msec=30"],
    stdout=subprocess.PIPE,
)


def stop(*_):
    rec.terminate()
    sys.exit(0)


signal.signal(signal.SIGTERM, stop)
signal.signal(signal.SIGINT, stop)
try:
    while True:
        chunk = rec.stdout.read(800)  # 50 ms
        if len(chunk) < 800:
            break
        a = array.array("h", chunk)
        print(f"{math.sqrt(sum(x * x for x in a) / len(a)) / 32768:.3f}", flush=True)
finally:
    rec.terminate()
