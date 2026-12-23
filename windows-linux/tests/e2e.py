"""Runs the real app: presses the talk key, and checks that the words land in another window.

Only the microphone is replaced, by a computer voice. It takes over the keyboard and clipboard, so don't run it on a computer in use.
Use: python tests/e2e.py <folder for screenshots>
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from PIL import ImageGrab
from pynput.keyboard import Controller, Key, KeyCode

sys.path.insert(0, str(Path(__file__).parent))
from say import say

WINDOWS = sys.platform == "win32"
HERE, SHOTS = Path(__file__).parent, Path(sys.argv[1])
TEMP = Path(tempfile.mkdtemp())
MURMUR = str(Path(sys.executable).with_name("murmur"))
keyboard, failed, processes = Controller(), [], []


def check(name, got, want):
    ok = want(got) if callable(want) else got == want
    print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"\n      got {got!r}"), flush=True)
    if not ok:
        failed.append(name)


def wait_for(get, good, seconds=40):
    end = time.time() + seconds
    while time.time() < end and not good(get()):
        time.sleep(0.1)
    return get()


def shell(script):
    return subprocess.run(["powershell", "-NoProfile", "-STA", "-Command", script], check=True, capture_output=True, text=True).stdout.strip()


def set_clipboard(text):
    if WINDOWS:
        shell(f"Set-Clipboard -Value '{text}'")
    else:
        subprocess.run(["xclip", "-selection", "clipboard", "-i"], input=text.encode(), stdout=subprocess.DEVNULL, check=True)


def get_clipboard():
    if WINDOWS:
        return shell("Get-Clipboard")
    return subprocess.run(["xclip", "-selection", "clipboard", "-o"], capture_output=True, text=True).stdout


def start(home, wav, **env):
    home.mkdir(exist_ok=True)
    p = subprocess.Popen([MURMUR], env=os.environ | {"MURMUR_HOME": str(home), "MURMUR_TEST_WAV": wav} | env)
    processes.append(p)
    log = home / "murmur.log"
    text = wait_for(lambda: log.read_text() if log.exists() else "", lambda t: "status: Ready" in t or "failed" in t, 400)
    if "status: Ready" not in text:
        sys.exit(f"Murmur didn't start:\n{text}")
    return p


def toggle_twice(home):
    env = os.environ | {"MURMUR_HOME": str(home)}  # the running copy is found through its folder
    subprocess.run([MURMUR, "toggle"], check=True, env=env)
    time.sleep(1)
    subprocess.run([MURMUR, "toggle"], check=True, env=env)


def open_target(name):
    out = TEMP / name
    processes.append(subprocess.Popen([sys.executable, str(HERE / "target.py"), str(out)]))
    wait_for(out.exists, bool)
    time.sleep(1.5)
    return lambda: out.read_text(encoding="utf-8")


def screenshot(name):
    SHOTS.mkdir(parents=True, exist_ok=True)
    ImageGrab.grab(xdisplay=None if WINDOWS else os.environ["DISPLAY"]).save(SHOTS / f"{sys.platform}-{name}.png")


def hold(seconds=1.0, shot=None):
    with keyboard.pressed(Key.ctrl_r):
        time.sleep(seconds)
        if shot:
            screenshot(shot)


def plain(text):
    return re.sub(r"[^a-z\n ]", "", text.lower()).strip()


def main():
    wav = say("Please send the report to the team by Thursday. New line. Thank you.", str(TEMP / "voice.wav"))
    want = "please send the report to the team by thursday\nthank you"
    home = TEMP / "home"
    app = start(home, wav)
    time.sleep(1)
    screenshot("window")

    set_clipboard("my own clipboard")
    read = open_target("one.txt")
    hold(shot="listening")
    check("held talk key: the words arrive", plain(wait_for(read, lambda t: plain(t) == want)), want)
    time.sleep(1)
    check("the clipboard is put back", get_clipboard(), "my own clipboard")
    screenshot("done")

    before = read()
    with keyboard.pressed(Key.ctrl_r):
        time.sleep(0.5)
        keyboard.tap(KeyCode.from_vk(0x23) if WINDOWS else Key.end)  # a harmless Ctrl+End
    time.sleep(4)
    check("a shortcut with the talk key doesn't dictate", read(), before)

    # Something on the clipboard that isn't plain text must survive.
    thing = SHOTS / f"{sys.platform}-done.png"
    if WINDOWS:
        shell(f"Set-Clipboard -Path '{thing.resolve()}'")
    else:
        subprocess.run(["xclip", "-selection", "clipboard", "-t", "image/png", "-i", str(thing)], stdout=subprocess.DEVNULL, check=True)
    read = open_target("two.txt")
    keyboard.tap(Key.ctrl_r)
    time.sleep(0.1)
    keyboard.tap(Key.ctrl_r)
    time.sleep(1)
    keyboard.tap(Key.ctrl_r)
    check("double tap: the words arrive", plain(wait_for(read, lambda t: plain(t) == want)), want)
    time.sleep(1)
    if WINDOWS:
        check("a copied file is still there", shell("(Get-Clipboard -Format FileDropList).Name"), thing.name)
    else:
        image = subprocess.run(["xclip", "-selection", "clipboard", "-o", "-t", "image/png"], capture_output=True).stdout
        check("a copied image is still there", image == thing.read_bytes(), True)

    again = subprocess.run([MURMUR], env=os.environ | {"MURMUR_HOME": str(home)}, capture_output=True, timeout=60)
    check("a second copy won't start", again.returncode, 1)
    log = (home / "murmur.log").read_text().lower()
    check("the log has no dictated words", "thursday" in log or "report" in log, False)

    if not WINDOWS:
        linux(app, home, wav)


def linux(app, home, wav):
    set_clipboard("my own clipboard")
    out = TEMP / "terminal.txt"
    processes.append(subprocess.Popen(["xterm", "-e", "sh", "-c", f"cat > {out}"]))
    time.sleep(2)
    hold()
    time.sleep(6)
    keyboard.tap(Key.enter)
    text = wait_for(lambda: out.read_text() if out.exists() else "", bool, 10)
    check("a terminal gets a single line", plain(text), "please send the report to the team by thursday thank you")

    read = open_target("three.txt")
    toggle_twice(home)
    check("murmur toggle works", wait_for(read, lambda t: "hank" in t), lambda t: "hank" in t)
    app.terminate()
    app.wait()

    # Wayland mode, with a stand-in for its clipboard tool. This doesn't test a real Wayland desktop.
    tools, copied = TEMP / "tools", TEMP / "copied.txt"
    tools.mkdir()
    (tools / "wl-copy").write_text(f"#!/bin/sh\ncat > {copied}\n")
    (tools / "wl-copy").chmod(0o755)
    start(TEMP / "wayland", wav, XDG_SESSION_TYPE="wayland", PATH=f"{tools}:{os.environ['PATH']}")
    toggle_twice(TEMP / "wayland")
    text = wait_for(lambda: copied.read_text() if copied.exists() else "", bool)
    check("Wayland mode copies the text", "hank" in text, True)
    screenshot("wayland")


try:
    main()
finally:
    try:
        screenshot("end")
    finally:
        for p in processes:
            p.kill()
        time.sleep(0.5)
        shutil.rmtree(TEMP, ignore_errors=True)
print("SOME FAILED: " + ", ".join(failed) if failed else "ALL PASSED")
sys.exit(bool(failed))
