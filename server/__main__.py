"""Start the StrixCharts server:  python -m server  [--no-browser]"""
from __future__ import annotations

import json
import logging
import os
import shlex
import shutil
import socket
import subprocess
import sys
import threading
import time
import urllib.request
import webbrowser
from pathlib import Path

import uvicorn

from . import config


def _wsl() -> bool:
    """Windows Subsystem for Linux (its browsers live on the Windows side)."""
    try:
        return "microsoft" in Path("/proc/version").read_text(errors="ignore").lower()
    except OSError:
        return False


def _run_opener(argv: list[str]) -> bool:
    """Run a browser opener; True when it says it opened something."""
    try:
        done = subprocess.run(argv, check=False, timeout=15,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return done.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def open_page(url: str) -> bool:
    """Open the app in this computer's browser. webbrowser.open() gives up silently when it finds nothing (servers
    without a desktop, containers, some WSL setups), so try the usual commands; False = nobody could open it."""
    if webbrowser.open(url):
        return True
    for command in filter(None, os.environ.get("BROWSER", "").split(os.pathsep)):
        try:
            argv = shlex.split(command)
        except ValueError:
            continue
        if not argv:
            continue
        if any("%s" in a for a in argv):
            argv = [a.replace("%s", url) for a in argv]
        else:
            argv = [*argv, url]
        if _run_opener(argv):
            return True
    openers = ["wslview"] if _wsl() else []
    openers += ["xdg-open", "gio", "sensible-browser", "open"]
    for name in openers:
        if shutil.which(name):
            if _run_opener([name, "open", url] if name == "gio" else [name, url]):
                return True
    return False


def show(url: str) -> None:
    """Open url, and say what to do when no browser could be started."""
    if not open_page(url):
        print(f"  Could not start a browser here; open {url} yourself.")


def running_here(port: int) -> dict | None:
    """Info about an StrixCharts server on this port, or None if the port is free / not StrixCharts."""
    try:
        with urllib.request.urlopen(f"http://{config.HOST}:{port}/api/health", timeout=1) as r:
            info = json.load(r)
            return info if info.get("app") in ("strixcharts", "orderflow") else None  # (versions before m20 were "orderflow")
    except Exception:
        return None


class QuietDisconnects(logging.Filter):
    """A browser tab closed abruptly makes the connection drop ("connection forcibly closed", WinError 10054 on
    Windows) with a long traceback. It is harmless; keep it out of the terminal."""
    def filter(self, record: logging.LogRecord) -> bool:
        e = record.exc_info[1] if record.exc_info else None
        return not isinstance(e, (ConnectionResetError, ConnectionAbortedError))


def port_free(port: int) -> bool:
    """Whether nothing listens on this port yet."""
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        try:
            s.bind((config.HOST, port))
            return True
        except OSError:
            return False


def main() -> None:
    open_browser = "--no-browser" not in sys.argv
    port = config.PORT

    # Another StrixCharts already on this port? If it is THIS folder, just open it.
    # If it is a different copy (e.g. an older version), use the next free port instead.
    for _ in range(10):
        info = running_here(port)
        if info is None:
            if port_free(port):
                break
            print(f"  Port {port} is used by another program; trying {port + 1}.")
            port += 1
            continue
        if info.get("root") == str(config.ROOT):
            url = f"http://localhost:{port}/"
            print(f"StrixCharts {config.VERSION} is already running at {url}")
            if open_browser:
                show(url)
            return
        print(f"  Port {port} is used by another StrixCharts copy ({info.get('version', 'older version')}); trying {port + 1}.")
        port += 1

    url = f"http://localhost:{port}/"
    if open_browser:
        def _open():
            # open the page only once the server answers (the very first start can take a while), at most 60 s
            for _ in range(240):
                if running_here(port):
                    break
                time.sleep(0.25)
            show(url)
        threading.Thread(target=_open, daemon=True).start()

    from .archive import cleanup_raw
    freed = cleanup_raw()
    if freed:
        print(f"  Freed {freed / 1e6:.0f} MB of downloads that were already converted.")

    print(f"\n  StrixCharts {config.VERSION} is running at {url}\n"
          f"  Keep this window open. Press Ctrl+C (or close it) to stop the app.\n")
    logging.getLogger("asyncio").addFilter(QuietDisconnects())
    uvicorn.run("server.app:app", host=config.HOST, port=port, log_level="warning")


if __name__ == "__main__":
    main()
