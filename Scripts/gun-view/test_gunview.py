"""python3 Scripts/gun-view/test_gunview.py"""
import unittest
from ctypes import sizeof

from sources import windows
from tracker import GunTracker


class TrackerTests(unittest.TestCase):
    def setUp(self):
        self.tracker = GunTracker()

    def gun(self, player=1):
        return self.tracker.snapshot()["guns"][player]

    def test_mouse_report_gives_aim_and_only_touches_its_gun(self):
        self.tracker.on_report(2, bytes([1, 0, 0xFF, 0x03, 0x00, 0x00]))
        self.assertEqual(self.gun(2)["aim"], (1, 0))
        self.assertEqual(self.gun(2)["counts"], [1023, 0])
        self.assertTrue(self.gun(2)["atEdge"])
        self.assertFalse(self.gun(1)["connected"])

    def test_a_held_trigger_is_one_shot(self):
        for buttons in (0, 1, 1, 0, 1):
            self.tracker.on_report(1, bytes([1, buttons, 0, 2, 0, 1]))
        self.assertEqual(self.gun()["shots"], 2)

    def test_keyboard_report_keeps_the_aim(self):
        self.tracker.on_report(1, bytes([1, 0, 0, 2, 0, 1]))
        self.tracker.on_report(1, bytes([2, 0, 0, 0x1E, 0, 0, 0, 0, 0]))
        self.assertEqual(self.gun()["counts"], [512, 256])
        self.assertEqual(set(self.gun()["raw"]), {1, 2})

    def test_unplugging_clears_the_aim(self):
        self.tracker.on_report(1, bytes([1, 0, 0, 2, 0, 1]))
        self.tracker.set_connected(1, False)
        self.assertIsNone(self.gun()["aim"])


class WindowsDecodingTests(unittest.TestCase):
    """The parts that run anywhere; layouts are the documented 64-bit sizes."""

    def test_struct_sizes(self):
        self.assertEqual((sizeof(windows.RawInputHeader), sizeof(windows.RawMouse), sizeof(windows.RawInputDevice)),
                         (24, 24, 16))

    def test_player_from_device_name(self):
        self.assertEqual(windows.player_in(r"\\?\HID#VID_0483&PID_5751&Col01#7&1#{378de44c}"), 2)
        self.assertIsNone(windows.player_in(r"\\?\HID#VID_046D&PID_5751&Col01#7&1#{378de44c}"))

    def test_buttons_stay_held_until_released(self):
        held = windows.next_buttons(0, 0x01)
        held = windows.next_buttons(held, 0x10)
        self.assertEqual(held, 0b101)
        self.assertEqual(windows.next_buttons(held, 0x02), 0b100)


if __name__ == "__main__":
    unittest.main()
