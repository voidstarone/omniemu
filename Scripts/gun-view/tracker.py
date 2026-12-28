"""What the guns last said. Sources write to a GunTracker, the server reads it."""
from __future__ import annotations

import threading
import time
from collections import deque

VENDOR_ID = 0x0483
# Same rule as PhysicalGunIdentity.reaperPlayer(forProductID:).
PLAYER_BY_PRODUCT = {0x5750: 1, 0x5740: 1, 0x5751: 2, 0x5741: 2}

# Raw aim range the gun's mouse reports use.
RAW_X_MAX = 1023
RAW_Y_MAX = 767

MOUSE_REPORT, JOYSTICK_REPORT = 1, 3  # same layout; report 2 is the keyboard


class _Gun:
    def __init__(self) -> None:
        self.connected = False
        self.aim = None         # (x, y), 0..1 from the screen's top left
        self.buttons = 0        # bit 0 trigger, 1 side/pedal, 2 magazine
        self.shots = 0
        self.last_shot = None   # aim at the last trigger pull
        self.last_report = None
        self.raw = {}           # report id -> hex of its latest report
        self.times = deque(maxlen=2000)


class GunTracker:
    """Thread-safe: one source thread writes, HTTP threads take snapshots."""

    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._guns = {1: _Gun(), 2: _Gun()}
        self._error = None

    def set_error(self, message: str | None) -> None:
        with self._lock:
            self._error = message

    def set_connected(self, player: int, connected: bool) -> None:
        with self._lock:
            if connected:
                self._guns[player].connected = True
            else:
                shots = self._guns[player].shots
                self._guns[player] = _Gun()
                self._guns[player].shots = shots

    def on_report(self, player: int, report: bytes) -> None:
        """A raw HID input report: id, buttons, X and Y (16-bit little endian)."""
        if not report:
            return
        with self._lock:
            gun = self._touch(player)
            gun.raw[report[0]] = report.hex(" ")
            if report[0] in (MOUSE_REPORT, JOYSTICK_REPORT) and len(report) >= 6:
                x = int.from_bytes(report[2:4], "little") / RAW_X_MAX
                y = int.from_bytes(report[4:6], "little") / RAW_Y_MAX
                self._update(gun, (x, y), report[1] & 7)

    def on_pointer(self, player: int, aim: tuple | None, buttons: int) -> None:
        """Decoded input, for systems that hide the raw mouse reports."""
        with self._lock:
            gun = self._touch(player)
            self._update(gun, aim or gun.aim, buttons)

    def snapshot(self) -> dict:
        now = time.monotonic()
        with self._lock:
            return {"error": self._error,
                    "guns": {player: self._describe(gun, now) for player, gun in self._guns.items()}}

    def _touch(self, player: int) -> _Gun:
        gun = self._guns[player]
        gun.connected = True
        gun.last_report = time.monotonic()
        gun.times.append(gun.last_report)
        return gun

    @staticmethod
    def _update(gun: _Gun, aim: tuple | None, buttons: int) -> None:
        gun.aim = aim
        if buttons & 1 and not gun.buttons & 1:
            gun.shots += 1
            gun.last_shot = aim
        gun.buttons = buttons

    @staticmethod
    def _describe(gun: _Gun, now: float) -> dict:
        return {
            "connected": gun.connected,
            "aim": gun.aim,
            "counts": gun.aim and [round(gun.aim[0] * RAW_X_MAX), round(gun.aim[1] * RAW_Y_MAX)],
            "atEdge": bool(gun.aim) and not all(0 < value < 1 for value in gun.aim),
            "buttons": gun.buttons,
            "shots": gun.shots,
            "lastShot": gun.last_shot,
            "age": None if gun.last_report is None else now - gun.last_report,
            "rate": sum(1 for stamp in gun.times if now - stamp <= 1),
            "raw": gun.raw,
        }
