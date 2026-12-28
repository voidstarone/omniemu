#!/usr/bin/env python3
"""Shows where both light guns point, live and in 3D, in a web browser.

    python3 Scripts/gun-view/gunview.py [--demo]

Needs only Python 3.9 or later. See README.md."""
from __future__ import annotations

import argparse
import json
import threading
import time
import webbrowser
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from sources import source_for
from tracker import GunTracker

WEB_ROOT = Path(__file__).resolve().parent / "web"
FRAME_SECONDS = 1 / 60


class Handler(SimpleHTTPRequestHandler):
    # Windows can map .js to text/plain, which browsers refuse for modules.
    extensions_map = {**SimpleHTTPRequestHandler.extensions_map, ".js": "text/javascript"}

    def __init__(self, *args, tracker: GunTracker, demo: bool, **kwargs) -> None:
        self.tracker, self.demo = tracker, demo
        super().__init__(*args, directory=str(WEB_ROOT), **kwargs)

    def do_GET(self) -> None:
        if self.path == "/events":
            self.stream()
        else:
            super().do_GET()

    def stream(self) -> None:
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        try:
            while True:
                state = {**self.tracker.snapshot(), "demo": self.demo}
                self.wfile.write(f"data: {json.dumps(state)}\n\n".encode())
                time.sleep(FRAME_SECONDS)
        except OSError:
            pass  # the page was closed

    def log_message(self, *_args) -> None:
        pass


def feed(source, tracker: GunTracker) -> None:
    try:
        source(tracker)
    except Exception as error:
        tracker.set_error(f"Gun input stopped: {error}")
        raise


def main() -> None:
    parser = argparse.ArgumentParser(description="Live 3D view of both light guns and the TV.")
    parser.add_argument("--demo", action="store_true", help="made-up guns, no hardware needed")
    parser.add_argument("--host", default="127.0.0.1", help="0.0.0.0 lets other machines watch (default: %(default)s)")
    parser.add_argument("--port", type=int, default=8750)
    parser.add_argument("--no-browser", action="store_true", help="do not open the page")
    options = parser.parse_args()

    tracker = GunTracker()
    source = source_for(options.demo)
    server = ThreadingHTTPServer((options.host, options.port), partial(Handler, tracker=tracker, demo=options.demo))
    threading.Thread(target=feed, args=(source, tracker), daemon=True).start()

    url = f"http://localhost:{options.port}/"
    print(f"Gun view: {url}  (Ctrl-C stops)", flush=True)
    if not options.no_browser:
        webbrowser.open(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
