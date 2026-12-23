"""Starts Murmur. "murmur toggle" starts or stops talking in the copy that is already running (Linux only)."""
import os
import queue
import socket
import sys
import threading
import time
import tkinter as tk
from concurrent.futures import ThreadPoolExecutor

from . import settings as st
from . import system as sy
from .audio import Recorder
from .keys import HotkeyMachine, name_of
from .settings import log
from .speech import SpeechEngine
from .text import compose
from .window import Bar, Window


class App:
    def __init__(self):
        self.system = sy.current()
        self.settings = st.load()
        self.machine = HotkeyMachine(self.settings.hotkey, self.settings.double_tap_hands_free)
        self.lock = threading.Lock()  # guards the machine, which the keyboard thread uses
        self.events: queue.SimpleQueue = queue.SimpleQueue()
        self.recorder, self.speech = Recorder(), SpeechEngine()
        # One thread each, so audio steps stay in order and the speech model does one thing at a time.
        self.audio, self.work = ThreadPoolExecutor(1), ThreadPoolExecutor(1)
        self.phase, self.session, self.message, self.started = "idle", 0, 0, 0.0

        self.root = tk.Tk(className="Murmur")
        self.window = Window(self.root, self.settings, self.changed, self._note(), self.system.can_listen)
        self.bar = Bar(self.root)
        self.root.protocol("WM_DELETE_WINDOW", self.quit)
        self.listener = None

    def _note(self) -> str:
        if self.system.missing:
            return f"Install these first, then reopen Murmur: {', '.join(self.system.missing)}."
        if self.system.can_listen:
            return "Hold the talk key, wait for “Listening”, talk, then let go. Esc cancels."
        return ("Your system uses Wayland, so Murmur can't use a talk key or paste for you. Set up a system shortcut that runs "
                "“murmur toggle”. Press it to start and stop, then paste with Ctrl+V.")

    def run(self):
        if self.system.can_listen:
            from pynput.keyboard import Listener

            self.listener = Listener(on_press=lambda k: self.key(k, True), on_release=lambda k: self.key(k, False))
            self.listener.daemon = True
            self.listener.start()
            self.listener.wait()
        self.work.submit(self.load_speech)
        self.root.after(15, self.poll)
        self.root.mainloop()

    def quit(self):
        self.window.flush()
        self.root.destroy()
        os._exit(0)  # a download or a recording may still be running

    def changed(self):
        with self.lock:
            self.machine.hotkey, self.machine.double_tap = self.settings.hotkey, self.settings.double_tap_hands_free
        try:
            st.save(self.settings)
        except OSError as e:
            self.window.status.config(text=f"Couldn't save the settings: {e.strerror}")

    # These run on other threads, and only put things in the queue.

    def key(self, key, down):
        with self.lock:
            for output in self.machine.handle(name_of(key), down, time.monotonic()):
                self.events.put((output, None))

    def load_speech(self) -> bool:
        try:
            self.speech.load(lambda text: self.events.put(("status", text)))
        except Exception as e:
            log(f"speech model failed: {type(e).__name__}: {e}")
            self.events.put(("status", "The speech model couldn't be loaded. Check your internet connection, then dictate to try again."))
            return False
        self.events.put(("status", "Ready"))
        return True

    # These run on the window's thread.

    def poll(self):
        try:
            while True:
                name, value = self.events.get_nowait()
                getattr(self, f"on_{name}")(value)
        except queue.Empty:
            pass
        if self.phase in ("starting", "listening") and time.monotonic() - self.started > self.settings.max_minutes * 60:
            self.on_stop(None)
        self.root.after(15, self.poll)

    def on_status(self, text):
        self.window.status.config(text=text)
        log(f"status: {text}")

    def on_toggle(self, _):
        self.on_stop(None) if self.phase in ("starting", "listening") else self.on_start(None)

    def on_start(self, _):
        if self.phase != "idle":
            self.reset_keys()  # still writing the last one
            return
        if self.system.missing:
            self.reset_keys()
            self.show_message(f"Install {' and '.join(self.system.missing)} first")
            return
        self.phase, self.started = "starting", time.monotonic()
        self.session += 1
        session = self.session

        def start():
            try:
                self.recorder.start(lambda: self.events.put(("listening", session)))
            except Exception as e:
                log(f"microphone failed: {type(e).__name__}: {e}")
                self.events.put(("mic_failed", session))

        self.audio.submit(start)

    def on_listening(self, session):
        if session == self.session and self.phase == "starting":
            self.phase = "listening"
            log(f"listening after {(time.monotonic() - self.started) * 1000:.0f}ms")
            self.show("Listening", active=True)

    def on_mic_failed(self, session):
        if session == self.session and self.phase in ("starting", "listening"):
            self.reset_keys()
            self.phase = "idle"
            self.show_message("The microphone didn't open. Check that it's connected and allowed")

    def on_hands_free(self, _):
        pass  # the key logic keeps track of it

    def on_cancel(self, _):
        if self.phase in ("starting", "listening"):
            self.phase = "idle"
            self.bar.hide()
            self.audio.submit(self.recorder.stop)

    def on_stop(self, _):
        if self.phase not in ("starting", "listening"):
            return
        self.reset_keys()
        self.phase = "working"
        self.show("Writing")

        def stop():
            time.sleep(0.15)  # the end of the last word
            return self.recorder.stop()

        recording = self.audio.submit(stop)
        self.work.submit(self.write, recording)

    def write(self, recording):
        """Runs on the speech thread. Text is never logged."""
        message = None
        try:
            samples, rate = recording.result()
            if not self.load_speech():
                raise sy.Problem("The speech model isn't ready")
            t = time.monotonic()
            raw = self.speech.transcribe(samples, rate)
            heard = time.monotonic() - t
            message = self.insert(raw) if raw else "Didn't catch that"
            log(f"done audio={len(samples) / rate:.1f}s speech={heard:.1f}s")
        except sy.Problem as e:
            message = str(e)
        except Exception as e:
            log(f"dictation failed: {type(e).__name__}")
            message = "Something went wrong. The text wasn't inserted"
        self.events.put(("done", message))

    def insert(self, raw) -> str | None:
        s, app = self.settings, self.system.active_app()
        result = compose(raw, s, s.style_for(app))
        if not result.text and not result.press_return:
            return "Nothing to insert"
        text = result.text + (" " if s.trailing_space and result.text and not result.press_return else "")
        if not self.system.can_insert:
            self.system.copy(text)
            return "Copied. Press Ctrl+V to paste"
        # A talk key that is still down would turn typed letters into shortcuts.
        limit = time.monotonic() + 3
        while time.monotonic() < limit:
            with self.lock:
                if self.machine.hotkey not in self.machine.down:
                    break
            time.sleep(0.02)
        with self.lock:
            self.machine.paused = True  # Murmur's own key presses aren't shortcuts
        try:
            sy.insert(self.system, text, s.is_terminal(app), s.always_type, result.press_return)
            time.sleep(0.1)
        finally:
            with self.lock:
                self.machine.paused = False
        return None

    def on_done(self, message):
        self.phase = "idle"
        self.show_message(message) if message else self.bar.hide()

    def reset_keys(self):
        with self.lock:
            self.machine.reset()

    def show(self, text, active=False):
        self.message += 1
        if self.settings.show_bar:
            self.bar.show(text, active)

    def show_message(self, text):
        self.message += 1
        this = self.message
        self.bar.show(text)  # problems are shown even if the bar is off
        self.root.after(2500, lambda: self.bar.hide() if this == self.message and self.phase == "idle" else None)


def socket_path() -> str:
    return os.path.join(os.environ.get("XDG_RUNTIME_DIR") or st.folder(), "murmur.sock")


def toggle() -> bool:
    """Asks the running copy to start or stop. False if there isn't one."""
    with socket.socket(socket.AF_UNIX) as s:
        try:
            s.connect(socket_path())
            s.sendall(b"toggle")
        except OSError:
            return False
    return True


def serve(app: App) -> None:
    path = socket_path()
    if os.path.exists(path):
        os.unlink(path)  # left over from a crash
    server = socket.socket(socket.AF_UNIX)
    old = os.umask(0o177)  # only this user can connect
    try:
        server.bind(path)
    finally:
        os.umask(old)
    server.listen()

    def wait():
        while True:
            connection, _ = server.accept()
            with connection:
                connection.settimeout(1)
                try:
                    if connection.recv(16) == b"toggle":
                        app.events.put(("toggle", None))
                except OSError:
                    pass

    threading.Thread(target=wait, daemon=True).start()


def running() -> bool:
    with socket.socket(socket.AF_UNIX) as s:
        try:
            s.connect(socket_path())
        except OSError:
            return False
    return True


def main():
    windows = sys.platform == "win32"
    if sys.stderr is None:  # Windows gives apps without a console nowhere to print, which breaks the download's progress bar
        sys.stdout = sys.stderr = open(os.devnull, "w")
    if sys.argv[1:] == ["toggle"] and not windows:
        if not toggle():
            sys.exit("Murmur isn't running. Open it first.")
        return
    if sys.argv[1:]:
        sys.exit("Use: murmur" + ("" if windows else "  or  murmur toggle"))
    if windows:
        import ctypes

        ctypes.WinDLL("shcore").SetProcessDpiAwareness(1)  # sharp text on high-resolution screens
    st.folder().mkdir(parents=True, exist_ok=True, mode=0o700)
    if not windows and running():
        sys.exit("Murmur is already running.")
    app = App()
    if windows:
        if not app.system.only_copy():
            sys.exit("Murmur is already running.")
    else:
        serve(app)
    app.run()


if __name__ == "__main__":
    main()
