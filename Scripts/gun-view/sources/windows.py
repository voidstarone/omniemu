"""Windows: Raw Input. Windows keeps mouse devices to itself, so the raw
reports cannot be read; Raw Input still tells the two guns apart and gives
each one's absolute position, scaled to 0..65535."""
import ctypes
import re
from ctypes import POINTER, Structure, byref, c_int32, c_ssize_t, c_size_t, c_uint16, c_uint32, c_void_p, c_wchar_p, sizeof

from tracker import PLAYER_BY_PRODUCT, VENDOR_ID

WM_INPUT_DEVICE_CHANGE, WM_INPUT = 0x00FE, 0x00FF
GIDC_ARRIVAL = 1
RIDEV_INPUTSINK, RIDEV_DEVNOTIFY = 0x0100, 0x2000
RID_INPUT, RIDI_DEVICENAME = 0x10000003, 0x20000007
RIM_TYPEMOUSE = 0
MOUSE_MOVE_ABSOLUTE = 0x01
HWND_MESSAGE = -3
ABSOLUTE_MAX = 65535
# Raw Input's (down, up) flags for the tracker's button bits.
BUTTON_FLAGS = ((0x01, 0x02), (0x04, 0x08), (0x10, 0x20))


class RawInputDevice(Structure):
    _fields_ = [("usage_page", c_uint16), ("usage", c_uint16), ("flags", c_uint32), ("window", c_void_p)]


class RawInputHeader(Structure):
    _fields_ = [("type", c_uint32), ("size", c_uint32), ("device", c_void_p), ("wparam", c_size_t)]


class RawMouse(Structure):
    _fields_ = [("flags", c_uint16), ("_padding", c_uint16), ("button_flags", c_uint16), ("button_data", c_uint16),
                ("raw_buttons", c_uint32), ("x", c_int32), ("y", c_int32), ("extra", c_uint32)]


class RawMouseInput(Structure):
    _fields_ = [("header", RawInputHeader), ("mouse", RawMouse)]


def player_in(device_name: str):
    match = re.search(r"VID_([0-9A-F]{4})&PID_([0-9A-F]{4})", device_name, re.IGNORECASE)
    if match and int(match[1], 16) == VENDOR_ID:
        return PLAYER_BY_PRODUCT.get(int(match[2], 16))
    return None


def next_buttons(held: int, flags: int) -> int:
    for bit, (down, up) in enumerate(BUTTON_FLAGS):
        if flags & down:
            held |= 1 << bit
        if flags & up:
            held &= ~(1 << bit)
    return held


def run(tracker) -> None:
    from ctypes import wintypes

    user32 = ctypes.WinDLL("user32", use_last_error=True)
    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    window_procedure = ctypes.WINFUNCTYPE(c_ssize_t, c_void_p, c_uint32, c_size_t, c_ssize_t)

    class WindowClass(Structure):
        _fields_ = [("style", c_uint32), ("procedure", window_procedure), ("class_extra", c_int32),
                    ("window_extra", c_int32), ("instance", c_void_p), ("icon", c_void_p), ("cursor", c_void_p),
                    ("background", c_void_p), ("menu_name", c_wchar_p), ("class_name", c_wchar_p)]

    kernel32.GetModuleHandleW.restype = c_void_p
    kernel32.GetModuleHandleW.argtypes = [c_wchar_p]
    user32.DefWindowProcW.restype = c_ssize_t
    user32.DefWindowProcW.argtypes = [c_void_p, c_uint32, c_size_t, c_ssize_t]
    user32.RegisterClassW.argtypes = [POINTER(WindowClass)]
    user32.CreateWindowExW.restype = c_void_p
    user32.CreateWindowExW.argtypes = [c_uint32, c_wchar_p, c_wchar_p, c_uint32, c_int32, c_int32, c_int32, c_int32,
                                       c_void_p, c_void_p, c_void_p, c_void_p]
    user32.RegisterRawInputDevices.argtypes = [POINTER(RawInputDevice), c_uint32, c_uint32]
    user32.GetRawInputData.restype = c_uint32
    user32.GetRawInputData.argtypes = [c_void_p, c_uint32, c_void_p, POINTER(c_uint32), c_uint32]
    user32.GetRawInputDeviceInfoW.restype = c_uint32
    user32.GetRawInputDeviceInfoW.argtypes = [c_void_p, c_uint32, c_void_p, POINTER(c_uint32)]

    players, held = {}, {1: 0, 2: 0}

    def look_up(device):
        size = c_uint32(0)
        user32.GetRawInputDeviceInfoW(device, RIDI_DEVICENAME, None, byref(size))
        name = ctypes.create_unicode_buffer(size.value + 1)
        user32.GetRawInputDeviceInfoW(device, RIDI_DEVICENAME, name, byref(size))
        return player_in(name.value)

    def on_input(handle):
        # Only mice are registered, so every packet fits this struct.
        packet, size = RawMouseInput(), c_uint32(sizeof(RawMouseInput))
        read = user32.GetRawInputData(handle, RID_INPUT, byref(packet), byref(size), sizeof(RawInputHeader))
        if read == 0xFFFFFFFF or packet.header.type != RIM_TYPEMOUSE:
            return
        device = packet.header.device
        if device not in players:
            players[device] = look_up(device)
        player, mouse = players[device], packet.mouse
        if not player:
            return
        aim = (mouse.x / ABSOLUTE_MAX, mouse.y / ABSOLUTE_MAX) if mouse.flags & MOUSE_MOVE_ABSOLUTE else None
        held[player] = next_buttons(held[player], mouse.button_flags)
        tracker.on_pointer(player, aim, held[player])

    def on_device_change(change, device):
        if change == GIDC_ARRIVAL:
            players[device] = look_up(device)
            if players[device]:
                tracker.set_connected(players[device], True)
        else:
            player = players.pop(device, None)
            if player and player not in players.values():
                held[player] = 0
                tracker.set_connected(player, False)

    @window_procedure
    def procedure(window, message, wparam, lparam):
        if message == WM_INPUT:
            on_input(lparam)
        elif message == WM_INPUT_DEVICE_CHANGE:
            on_device_change(wparam, lparam)
        return user32.DefWindowProcW(window, message, wparam, lparam)

    instance = kernel32.GetModuleHandleW(None)
    window_class = WindowClass(procedure=procedure, instance=instance, class_name="GunView")
    user32.RegisterClassW(byref(window_class))
    window = user32.CreateWindowExW(0, "GunView", "GunView", 0, 0, 0, 0, 0, HWND_MESSAGE, None, instance, None)
    mice = RawInputDevice(0x01, 0x02, RIDEV_INPUTSINK | RIDEV_DEVNOTIFY, window)
    if not window or not user32.RegisterRawInputDevices(byref(mice), 1, sizeof(RawInputDevice)):
        raise ctypes.WinError(ctypes.get_last_error())

    message = wintypes.MSG()
    while user32.GetMessageW(byref(message), None, 0, 0) > 0:
        user32.DispatchMessageW(byref(message))
