"""Where gun input comes from. A source is a callable that takes the
GunTracker and feeds it until the process ends. Add a platform by adding a
module and a branch here."""
import sys


def source_for(demo: bool):
    if demo:
        from .demo import run
    elif sys.platform == "darwin":
        from .macos import run
    elif sys.platform == "win32":
        from .windows import run
    elif sys.platform.startswith("linux"):
        from .linux import run
    else:
        raise SystemExit(f"No gun input for {sys.platform}; try --demo")
    return run
