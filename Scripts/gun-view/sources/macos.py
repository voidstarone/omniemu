"""macOS: raw reports from IOKit's HID manager. The guns are opened shared,
so OmniEmu, its driver extension and the system keep receiving them."""
import ctypes
import time
from ctypes import CFUNCTYPE, POINTER, byref, c_char_p, c_int, c_int32, c_long, c_uint8, c_uint32, c_void_p

from tracker import PLAYER_BY_PRODUCT, VENDOR_ID

_cf = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
_iokit = ctypes.CDLL("/System/Library/Frameworks/IOKit.framework/IOKit")

_UTF8 = 0x08000100
_SINT32 = 3
_NOT_PERMITTED = 0xE00002E2

_DeviceCallback = CFUNCTYPE(None, c_void_p, c_int32, c_void_p, c_void_p)
_ReportCallback = CFUNCTYPE(None, c_void_p, c_int32, c_void_p, c_int, c_uint32, POINTER(c_uint8), c_long)


def _declare(library, name, result, *arguments):
    function = getattr(library, name)
    function.restype, function.argtypes = result, arguments
    return function


_string = _declare(_cf, "CFStringCreateWithCString", c_void_p, c_void_p, c_char_p, c_uint32)
_number = _declare(_cf, "CFNumberCreate", c_void_p, c_void_p, c_int, c_void_p)
_number_value = _declare(_cf, "CFNumberGetValue", c_uint8, c_void_p, c_int, c_void_p)
_dictionary = _declare(_cf, "CFDictionaryCreate", c_void_p, c_void_p, POINTER(c_void_p), POINTER(c_void_p),
                       c_long, c_void_p, c_void_p)
_current_run_loop = _declare(_cf, "CFRunLoopGetCurrent", c_void_p)
_run_loop_run = _declare(_cf, "CFRunLoopRun", None)
_manager_create = _declare(_iokit, "IOHIDManagerCreate", c_void_p, c_void_p, c_uint32)
_manager_match = _declare(_iokit, "IOHIDManagerSetDeviceMatching", None, c_void_p, c_void_p)
_manager_schedule = _declare(_iokit, "IOHIDManagerScheduleWithRunLoop", None, c_void_p, c_void_p, c_void_p)
_manager_open = _declare(_iokit, "IOHIDManagerOpen", c_uint32, c_void_p, c_uint32)
_manager_close = _declare(_iokit, "IOHIDManagerClose", c_uint32, c_void_p, c_uint32)
_on_attach = _declare(_iokit, "IOHIDManagerRegisterDeviceMatchingCallback", None, c_void_p, _DeviceCallback, c_void_p)
_on_detach = _declare(_iokit, "IOHIDManagerRegisterDeviceRemovalCallback", None, c_void_p, _DeviceCallback, c_void_p)
_on_report = _declare(_iokit, "IOHIDManagerRegisterInputReportCallback", None, c_void_p, _ReportCallback, c_void_p)
_device_property = _declare(_iokit, "IOHIDDeviceGetProperty", c_void_p, c_void_p, c_void_p)

_PRODUCT_ID = _string(None, b"ProductID", _UTF8)


def _vendor_match(vendor_id: int):
    keys = (c_void_p * 1)(_string(None, b"VendorID", _UTF8))
    values = (c_void_p * 1)(_number(None, _SINT32, byref(c_int32(vendor_id))))
    key_callbacks = c_void_p.in_dll(_cf, "kCFTypeDictionaryKeyCallBacks")
    value_callbacks = c_void_p.in_dll(_cf, "kCFTypeDictionaryValueCallBacks")
    return _dictionary(None, keys, values, 1, byref(key_callbacks), byref(value_callbacks))


def _player(device):
    value, number = c_int32(0), _device_property(device, _PRODUCT_ID)
    if number:
        _number_value(number, _SINT32, byref(value))
    return PLAYER_BY_PRODUCT.get(value.value)


def run(tracker, vendor_id: int = VENDOR_ID, player_of=_player) -> None:
    # Reports arrive hundreds of times a second: look each device up once.
    players = {}

    def attached(_context, _result, _sender, device):
        player = player_of(device)
        if player:
            players[device] = player
            tracker.set_connected(player, True)

    def detached(_context, _result, _sender, device):
        player = players.pop(device, None)
        if player and player not in players.values():
            tracker.set_connected(player, False)

    def reported(_context, _result, device, _kind, _report_id, data, length):
        player = players.get(device)
        if player:
            tracker.on_report(player, ctypes.string_at(data, length))

    # Named so ctypes keeps them alive while the run loop calls them.
    callbacks = _DeviceCallback(attached), _DeviceCallback(detached), _ReportCallback(reported)

    manager = _manager_create(None, 0)
    _manager_match(manager, _vendor_match(vendor_id))
    _on_attach(manager, callbacks[0], None)
    _on_detach(manager, callbacks[1], None)
    _on_report(manager, callbacks[2], None)
    _manager_schedule(manager, _current_run_loop(), c_void_p.in_dll(_cf, "kCFRunLoopDefaultMode"))

    while (status := _manager_open(manager, 0)) != 0:
        hint = ("Allow Input Monitoring for this terminal in System Settings > Privacy & Security, then restart it."
                if status == _NOT_PERMITTED else "Retrying.")
        tracker.set_error(f"Cannot open the guns ({status:#010x}). {hint}")
        _manager_close(manager, 0)
        time.sleep(2)
    tracker.set_error(None)
    _run_loop_run()
