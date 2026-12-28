"""Two made-up guns, sent through the real report decoder."""
import math
import time

from tracker import RAW_X_MAX, RAW_Y_MAX


def run(tracker) -> None:
    start = time.monotonic()
    while True:
        t = time.monotonic() - start
        for player in (1, 2):
            phase = t * (0.7 + 0.2 * player) + player * 2
            x = round((0.5 + 0.42 * math.sin(phase)) * RAW_X_MAX)
            y = round((0.5 + 0.38 * math.sin(phase * 1.6)) * RAW_Y_MAX)
            trigger = int((t + player * 0.6) % 1.5 < 0.12)
            tracker.on_report(player, bytes([1, trigger]) + x.to_bytes(2, "little") + y.to_bytes(2, "little"))
        time.sleep(1 / 100)
