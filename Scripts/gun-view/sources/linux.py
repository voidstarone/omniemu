"""Linux: raw reports from /dev/hidraw*, read alongside the normal drivers."""
import glob
import os
import re
import select
import time

from tracker import PLAYER_BY_PRODUCT, VENDOR_ID


def _gun_nodes() -> dict:
    nodes = {}
    for path in glob.glob("/sys/class/hidraw/hidraw*"):
        try:
            with open(os.path.join(path, "device", "uevent")) as uevent:
                match = re.search(r"HID_ID=\w+:(\w+):(\w+)", uevent.read())
        except OSError:
            continue
        if match and int(match[1], 16) == VENDOR_ID:
            player = PLAYER_BY_PRODUCT.get(int(match[2], 16))
            if player:
                nodes["/dev/" + os.path.basename(path)] = player
    return nodes


def run(tracker) -> None:
    handles = {}  # fd -> (node, player)

    def close(fd: int) -> None:
        _, player = handles.pop(fd)
        os.close(fd)
        if all(other != player for _, other in handles.values()):
            tracker.set_connected(player, False)

    while True:
        nodes, error = _gun_nodes(), None
        for fd, (node, _) in list(handles.items()):
            if node not in nodes:
                close(fd)
        opened = {node for node, _ in handles.values()}
        for node, player in nodes.items():
            if node in opened:
                continue
            try:
                handles[os.open(node, os.O_RDONLY | os.O_NONBLOCK)] = (node, player)
                tracker.set_connected(player, True)
            except PermissionError:
                error = f"No permission to read {node}. Add the udev rule from the README, then replug the gun."
            except OSError as failure:
                error = f"Cannot open {node}: {failure}"
        tracker.set_error(error)
        _read_for_one_second(handles, close, tracker)


def _read_for_one_second(handles: dict, close, tracker) -> None:
    """Reads until a second passes, then returns so new guns are noticed."""
    deadline = time.monotonic() + 1
    while (left := deadline - time.monotonic()) > 0:
        if not handles:
            time.sleep(left)
            return
        for fd in select.select(list(handles), [], [], left)[0]:
            try:
                tracker.on_report(handles[fd][1], os.read(fd, 256))
            except BlockingIOError:
                pass
            except OSError:  # unplugged
                close(fd)
