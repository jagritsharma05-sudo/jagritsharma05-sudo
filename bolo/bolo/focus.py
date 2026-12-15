"""Find out which app / window / browser tab is in front, to decide whether you are 'writing'."""
from __future__ import annotations

import platform
import subprocess

SYSTEM = platform.system()


def _run(cmd: list[str], timeout: float = 0.8) -> str:
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout).stdout.strip()
    except Exception:
        return ""


def _mac() -> dict:
    app = _run(["osascript", "-e",
                'tell application "System Events" to get name of first application process whose frontmost is true'])
    info = {"app": app, "title": "", "url": ""}
    if app in ("Google Chrome", "Arc", "Brave Browser", "Microsoft Edge", "Chromium", "Vivaldi", "Comet"):
        info["url"] = _run(["osascript", "-e", f'tell application "{app}" to get URL of active tab of front window'])
        info["title"] = _run(["osascript", "-e", f'tell application "{app}" to get title of active tab of front window'])
    elif app == "Safari":
        info["url"] = _run(["osascript", "-e", 'tell application "Safari" to get URL of front document'])
        info["title"] = _run(["osascript", "-e", 'tell application "Safari" to get name of front document'])
    else:
        info["title"] = _run(["osascript", "-e",
                              'tell application "System Events" to tell (first process whose frontmost is true) '
                              'to get name of front window'])
    return info


def _windows() -> dict:
    import ctypes
    from ctypes import wintypes

    user32 = ctypes.windll.user32
    hwnd = user32.GetForegroundWindow()
    n = user32.GetWindowTextLengthW(hwnd)
    buf = ctypes.create_unicode_buffer(n + 1)
    user32.GetWindowTextW(hwnd, buf, n + 1)
    pid = wintypes.DWORD()
    user32.GetWindowThreadProcessId(hwnd, ctypes.byref(pid))
    app = ""
    try:
        import psutil

        app = psutil.Process(pid.value).name()
    except Exception:
        pass
    # Browsers put the page title (e.g. "ChatGPT", "Claude") in the window title.
    return {"app": app, "title": buf.value, "url": ""}


def _linux() -> dict:
    # X11 via xdotool (Wayland desktops don't let apps see other windows; then this returns "")
    title = _run(["xdotool", "getactivewindow", "getwindowname"])
    cls = _run(["xdotool", "getactivewindow", "getwindowclassname"])
    if not title:  # no window manager hint: fall back to the window that has keyboard focus
        title = _run(["xdotool", "getwindowfocus", "-f", "getwindowname"])
    return {"app": cls, "title": title, "url": ""}


def frontmost() -> dict:
    try:
        if SYSTEM == "Darwin":
            return _mac()
        if SYSTEM == "Windows":
            return _windows()
        return _linux()
    except Exception:
        return {"app": "", "title": "", "url": ""}


def matches(info: dict, patterns: list[str]) -> bool:
    hay = " ".join(str(info.get(k, "")) for k in ("app", "title", "url")).lower()
    return any(str(p).lower() in hay for p in patterns if str(p).strip())


def describe(info: dict) -> str:
    return info.get("url") or info.get("title") or info.get("app") or "unknown window"


# -- remembering / restoring focus (needed when you click Bolo's floating button) --
def remember():
    try:
        if SYSTEM == "Darwin":
            return ("mac", _run(["osascript", "-e",
                                 'tell application "System Events" to get name of first application process whose frontmost is true']))
        if SYSTEM == "Windows":
            import ctypes

            return ("win", ctypes.windll.user32.GetForegroundWindow())
        return ("x11", _run(["xdotool", "getactivewindow"]))
    except Exception:
        return None


def restore(token) -> None:
    if not token or not token[1]:
        return
    kind, ref = token
    try:
        if kind == "mac" and ref not in ("Python", "Bolo"):
            _run(["osascript", "-e", f'tell application "{ref}" to activate'], timeout=2)
        elif kind == "win":
            import ctypes

            ctypes.windll.user32.SetForegroundWindow(ref)
        elif kind == "x11":
            _run(["xdotool", "windowactivate", "--sync", str(ref)], timeout=2)
    except Exception:
        pass
