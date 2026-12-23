"""Everything that touches other apps: which one is in front, the clipboard, and typing. Chosen per system at the bottom."""
import os
import shutil
import subprocess
import sys
import time


class Problem(Exception):
    """A message to show the user."""


class Windows:
    can_listen = can_insert = True
    missing: list[str] = []
    # Copies of other formats, or handles that can't be copied as memory.
    SKIP = {2, 3, 9, 14, *range(0x80, 0x90), *range(0x300, 0x400)}
    LIMIT = 64 * 1024 * 1024

    def __init__(self):
        import ctypes
        from ctypes import wintypes as w

        self.c = ctypes
        self.u, self.k = ctypes.WinDLL("user32", use_last_error=True), ctypes.WinDLL("kernel32", use_last_error=True)
        for lib, name, result, args in [
            (self.u, "GetForegroundWindow", w.HWND, []),
            (self.u, "GetWindowThreadProcessId", w.DWORD, [w.HWND, ctypes.POINTER(w.DWORD)]),
            (self.u, "OpenClipboard", w.BOOL, [w.HWND]),
            (self.u, "CloseClipboard", w.BOOL, []),
            (self.u, "EmptyClipboard", w.BOOL, []),
            (self.u, "EnumClipboardFormats", w.UINT, [w.UINT]),
            (self.u, "GetClipboardData", w.HANDLE, [w.UINT]),
            (self.u, "SetClipboardData", w.HANDLE, [w.UINT, w.HANDLE]),
            (self.u, "GetClipboardSequenceNumber", w.DWORD, []),
            (self.u, "RegisterClipboardFormatW", w.UINT, [w.LPCWSTR]),
            (self.u, "CreateWindowExW", w.HWND, [w.DWORD, w.LPCWSTR, w.LPCWSTR, w.DWORD, *[ctypes.c_int] * 4,
                                                 w.HWND, w.HMENU, w.HINSTANCE, w.LPVOID]),
            (self.u, "DestroyWindow", w.BOOL, [w.HWND]),
            (self.k, "OpenProcess", w.HANDLE, [w.DWORD, w.BOOL, w.DWORD]),
            (self.k, "QueryFullProcessImageNameW", w.BOOL, [w.HANDLE, w.DWORD, w.LPWSTR, ctypes.POINTER(w.DWORD)]),
            (self.k, "CloseHandle", w.BOOL, [w.HANDLE]),
            (self.k, "GlobalAlloc", w.HGLOBAL, [w.UINT, ctypes.c_size_t]),
            (self.k, "GlobalLock", w.LPVOID, [w.HGLOBAL]),
            (self.k, "GlobalUnlock", w.BOOL, [w.HGLOBAL]),
            (self.k, "GlobalSize", ctypes.c_size_t, [w.HGLOBAL]),
            (self.k, "GlobalFree", w.HGLOBAL, [w.HGLOBAL]),
            (self.k, "CreateMutexW", w.HANDLE, [w.LPVOID, w.BOOL, w.LPCWSTR]),
        ]:
            f = getattr(lib, name)
            f.restype, f.argtypes = result, args
        # These keep dictated text out of clipboard history and away from the cloud clipboard.
        self.private = {self.u.RegisterClipboardFormatW(n): b"\0\0\0\0" for n in (
            "ExcludeClipboardContentFromMonitorProcessing", "CanIncludeInClipboardHistory", "CanUploadToCloudClipboard")}
        self.mutex = None

    def only_copy(self) -> bool:
        self.mutex = self.k.CreateMutexW(None, False, "MurmurDictation")
        return self.c.get_last_error() != 183  # already exists

    def active_app(self) -> str:
        pid = self.c.wintypes.DWORD()
        self.u.GetWindowThreadProcessId(self.u.GetForegroundWindow(), self.c.byref(pid))
        process = self.k.OpenProcess(0x1000, False, pid.value)
        if not process:
            return ""
        size = self.c.wintypes.DWORD(1024)
        path = self.c.create_unicode_buffer(size.value)
        found = self.k.QueryFullProcessImageNameW(process, 0, path, self.c.byref(size))
        self.k.CloseHandle(process)
        return path.value.rsplit("\\", 1)[-1] if found else ""

    def _open(self, owner=None):
        for _ in range(20):  # another app may be using it for a moment
            if self.u.OpenClipboard(owner):
                return
            time.sleep(0.025)
        raise Problem("The clipboard is busy")

    def _snapshot(self) -> dict[int, bytes] | None:
        """None if there is too much to copy."""
        saved, total, fmt = {}, 0, 0
        self._open()
        try:
            while fmt := self.u.EnumClipboardFormats(fmt):
                if fmt in self.SKIP:
                    continue
                handle = self.u.GetClipboardData(fmt)
                size = self.k.GlobalSize(handle) if handle else 0
                total += size
                if total > self.LIMIT:
                    return None
                if size and (place := self.k.GlobalLock(handle)):
                    saved[fmt] = self.c.string_at(place, size)
                    self.k.GlobalUnlock(handle)
        finally:
            self.u.CloseClipboard()
        return saved

    def _write(self, items: dict[int, bytes], unless_changed_since: int | None = None) -> int:
        # Windows only accepts data from an app that owns a window, so this makes a hidden one.
        owner = self.u.CreateWindowExW(0, "STATIC", None, 0, 0, 0, 0, 0, None, None, None, None)
        try:
            self._open(owner)
        except Problem:
            self.u.DestroyWindow(owner)
            raise
        try:
            if unless_changed_since is not None and self.u.GetClipboardSequenceNumber() != unless_changed_since:
                return 0
            self.u.EmptyClipboard()
            for fmt, data in items.items():
                handle = self.k.GlobalAlloc(0x0002, len(data))
                place = self.k.GlobalLock(handle)
                self.c.memmove(place, data, len(data))
                self.k.GlobalUnlock(handle)
                if not self.u.SetClipboardData(fmt, handle):
                    self.k.GlobalFree(handle)
        finally:
            self.u.CloseClipboard()
            self.u.DestroyWindow(owner)
        return self.u.GetClipboardSequenceNumber()

    def paste(self, text: str) -> bool:
        saved = self._snapshot()
        if saved is None:
            return False
        count = self._write({13: (text.replace("\n", "\r\n") + "\0").encode("utf-16-le"), **self.private})
        from pynput.keyboard import Controller, Key, KeyCode

        keyboard = Controller()
        with keyboard.pressed(Key.ctrl_l):
            keyboard.tap(KeyCode.from_vk(0x56))
        time.sleep(0.45)  # the other app reads the clipboard on its own time
        if saved:  # what was there is already in the history, so don't add it twice
            _, *flags = self.private
            saved |= {f: self.private[f] for f in flags}
        self._write(saved, unless_changed_since=count)
        return True

    def type(self, text: str) -> None:
        from pynput.keyboard import Controller, Key

        keyboard = Controller()
        for i, line in enumerate(text.split("\n")):
            if i:
                with keyboard.pressed(Key.shift):
                    keyboard.tap(Key.enter)
            for start in range(0, len(line), 16):
                keyboard.type(line[start:start + 16])
                time.sleep(0.006)

    def press_return(self) -> None:
        from pynput.keyboard import Controller, Key

        Controller().tap(Key.enter)


def _run(*command, text: str | None = None) -> str | None:
    """None if it failed. Tools like xclip stay open in the background, so only reading commands get their output captured."""
    reading = text is None
    try:
        r = subprocess.run(command, input=None if reading else text.encode(), timeout=5, check=True,
                           stdin=subprocess.DEVNULL if reading else None,
                           stdout=subprocess.PIPE if reading else subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except (subprocess.SubprocessError, OSError):
        return None
    return r.stdout.decode("utf-8", "replace") if reading else ""


class X11:
    can_listen = can_insert = True
    TEXT = {"UTF8_STRING", "STRING", "TEXT", "COMPOUND_TEXT", "TIMESTAMP", "TARGETS", "MULTIPLE", "SAVE_TARGETS", "DELETE",
            "INSERT_PROPERTY", "INSERT_SELECTION"}

    def __init__(self):
        self.missing = [t for t in ("xclip", "xdotool") if not shutil.which(t)]

    def active_app(self) -> str:
        from Xlib import X, display, error

        d = display.Display()
        try:
            active = d.screen().root.get_full_property(d.intern_atom("_NET_ACTIVE_WINDOW"), X.AnyPropertyType)
            if not active or not active.value[0]:
                return ""
            names = d.create_resource_object("window", active.value[0]).get_wm_class()
            return names[1] if names else ""
        except error.XError:
            return ""
        finally:
            d.close()

    def _read(self) -> str | None:
        return _run("xclip", "-selection", "clipboard", "-o", "-t", "UTF8_STRING")

    def _write(self, text: str) -> None:
        if _run("xclip", "-selection", "clipboard", "-i", text=text) is None:
            raise Problem("Couldn't use the clipboard")

    def paste(self, text: str) -> bool:
        kinds = (_run("xclip", "-selection", "clipboard", "-o", "-t", "TARGETS") or "").split()
        if any(k not in self.TEXT and not k.startswith("text/plain") for k in kinds):
            return False  # an image, files or formatted text, which couldn't be put back
        saved = self._read() if kinds else ""
        if saved is None:
            return False
        self._write(text)
        self._tool("key", "--clearmodifiers", "ctrl+v")
        time.sleep(0.45)  # the other app reads the clipboard on its own time
        if self._read() == text:  # leave it alone if something newer was copied
            self._write(saved)
        return True

    def type(self, text: str) -> None:
        for i, line in enumerate(text.split("\n")):
            if i:
                self._tool("key", "--clearmodifiers", "shift+Return")
            for start in range(0, len(line), 100):  # short pieces, so none can time out
                self._tool("type", "--clearmodifiers", "--delay", "8", "--", line[start:start + 100])

    def press_return(self) -> None:
        self._tool("key", "--clearmodifiers", "Return")

    @staticmethod
    def _tool(*args) -> None:
        if _run("xdotool", *args) is None:
            raise Problem("Couldn't type into that app")


class Wayland:
    """Wayland doesn't let apps watch the keyboard or type into others, so this only fills the clipboard."""
    can_listen = can_insert = False

    def __init__(self):
        self.missing = [t for t in ("wl-copy",) if not shutil.which(t)]

    def active_app(self) -> str:
        return ""

    def copy(self, text: str) -> None:
        if _run("wl-copy", text=text) is None:
            raise Problem("Couldn't use the clipboard")


def current():
    if sys.platform == "win32":
        return Windows()
    if sys.platform.startswith("linux"):
        return Wayland() if os.environ.get("XDG_SESSION_TYPE") == "wayland" or not os.environ.get("DISPLAY") else X11()
    raise SystemExit("This version is for Windows and Linux. On a Mac, use the app in the main folder.")


def insert(system, text: str, is_terminal: bool, always_type: bool, press_return: bool) -> None:
    if text:
        # Terminals don't agree on a paste key, so text is typed there. It never has line breaks.
        if is_terminal or always_type or not system.paste(text):
            system.type(text)
    if press_return:
        system.press_return()
