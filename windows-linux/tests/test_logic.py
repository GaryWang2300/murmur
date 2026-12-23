"""Checks that need no microphone, screen or speech model. The text cases match SelfTest.swift in the Mac app."""
import json
import os
import sys

import numpy as np
import pytest

from murmur import settings as st
from murmur.keys import HotkeyMachine
from murmur.speech import split
from murmur.text import compose

NATURAL, CASUAL, TERMINAL, VERBATIM = "Natural", "Casual message", "Terminal", "Word for word"


@pytest.fixture
def s():
    return st.Settings(vocabulary=["Ghostty", "iPhone"], replacements=[{"from": "clod", "to": "Claude"}],
                       snippets=[{"from": "my address", "to": "1 Main St\\nSpringfield"}])


@pytest.mark.parametrize("spoken,style,want", [
    ("Um, so I think, uh, we should go.", NATURAL, "So I think, we should go."),
    ("Send the the file by Friday, um.", NATURAL, "Send the file by Friday."),
    ("I had had enough of that that day.", NATURAL, "I had had enough of that that day."),
    ("The umbrella is in the drum.", NATURAL, "The umbrella is in the drum."),
    ("Dear Sam, new line, thank you.", NATURAL, "Dear Sam\nThank you."),
    ("First point. New paragraph. Second point.", NATURAL, "First point.\n\nSecond point."),
    ("Keep this. Delete me. Scratch that. And this.", NATURAL, "Keep this. And this."),
    ("Lunch at noon, scratch that, lunch at one.", NATURAL, "Lunch at one."),
    ("ask clod to open ghostty on my iphone", NATURAL, "Ask Claude to open Ghostty on my iPhone"),
    ("My address.", NATURAL, "1 Main St\nSpringfield"),
    ("Ship it to my address please.", NATURAL, "Ship it to 1 Main St\nSpringfield please."),
    ("See You At Noon.", CASUAL, "see you at noon"),
    ("Wait for it...", CASUAL, "wait for it..."),
    ("List files new line", TERMINAL, "List files"),
    ("One new line two", TERMINAL, "One two"),
    ("Add a new line to the config file.", TERMINAL, "Add a new line to the config file."),
    ("Add a new line to the config file.", NATURAL, "Add a new line to the config file."),
    ("Start a new paragraph about pricing.", NATURAL, "Start a new paragraph about pricing."),
    ("Start a new paragraph about pricing.", TERMINAL, "Start a new paragraph about pricing."),
    ("My address.", TERMINAL, "1 Main St Springfield"),
    ("Um, the the end.", VERBATIM, "Um, the the end."),
    ("Version 2.5 costs $3.50, ok?", NATURAL, "Version 2.5 costs $3.50, ok?"),
    ("um", NATURAL, ""),
])
def test_text(s, spoken, style, want):
    assert compose(spoken, s, s.style(style)).text == want


def test_replacement_is_literal(s):
    s.replacements = [{"from": "slash one", "to": r"\1 \g<0>"}]
    assert compose("say slash one", s, s.style(VERBATIM)).text == r"say \1 \g<0>"


def test_press_enter(s):
    assert not compose("Run it. Press enter.", s, s.style(NATURAL)).press_return
    s.commands[3]["enabled"] = True
    r = compose("Run it, press enter.", s, s.style(NATURAL))
    assert (r.text, r.press_return) == ("Run it", True)


def test_styles_for_apps(s):
    assert s.style_for("WindowsTerminal.exe").name == "Terminal"
    assert s.style_for("Gnome-terminal-server").name == "Terminal"
    assert s.style_for("notepad.exe").name == "Natural"
    s.app_styles = [{"app": "slack.exe", "style": "Casual message"}, {"app": "kitty", "style": "Natural"}]
    assert s.style_for("Slack.exe").name == "Casual message"
    assert s.style_for("kitty").single_line  # terminals never get line breaks


# Keys

def run(events, **options):
    m = HotkeyMachine(**options)
    return [m.handle(k, d, t) for k, d, t in events], m


def test_hold():
    assert run([("ctrl_r", 1, 0), ("ctrl_r", 0, 1)])[0] == [["start"], ["stop"]]
    assert run([("ctrl_l", 1, 0)])[0] == [[]]


def test_keyboard_repeat_is_ignored():
    out, _ = run([("ctrl_r", 1, 0)] + [("ctrl_r", 1, 0.5 + i * 0.03) for i in range(100)] + [("ctrl_r", 0, 4)])
    assert [o for o in out if o] == [["start"], ["stop"]]


def test_double_tap():
    out, m = run([("ctrl_r", 1, 0), ("ctrl_r", 0, 0.1), ("ctrl_r", 1, 0.3), ("ctrl_r", 0, 0.4), ("other", 1, 2),
                  ("other", 0, 2.1), ("ctrl_r", 1, 5), ("ctrl_r", 0, 5.1), ("ctrl_r", 1, 5.3)])
    assert out == [["start"], ["cancel"], ["start", "hands_free"], [], [], [], ["stop"], [], ["start"]]
    assert run([("ctrl_r", 1, 0), ("ctrl_r", 0, 0.1), ("ctrl_r", 1, 0.3)], double_tap=False)[0][-1] == ["start"]


def test_shortcuts_with_the_talk_key_cancel():
    assert run([("ctrl_r", 1, 0), ("other", 1, 0.5), ("ctrl_r", 0, 1)])[0] == [["start"], ["cancel"], []]


def test_esc():
    assert run([("esc", 1, 0)])[0] == [[]]
    assert run([("ctrl_r", 1, 0), ("ctrl_r", 0, 0.1), ("ctrl_r", 1, 0.3), ("ctrl_r", 0, 0.4), ("esc", 1, 2)])[0][-1] == ["cancel"]


def test_part_of_a_combination():
    assert run([("shift_l", 1, 0), ("ctrl_r", 1, 0.1)])[0][-1] == []


def test_missed_releases():
    assert run([("cmd_l", 1, 0), ("ctrl_r", 1, 60)])[0][-1] == ["start"]
    out, _ = run([("ctrl_r", 1, 0), ("ctrl_r", 1, 60), ("ctrl_r", 0, 61)])
    assert out == [["start"], [], ["stop"]]


def test_paused():
    m = HotkeyMachine()
    m.paused = True
    assert m.handle("ctrl_r", True, 0) == [] and "ctrl_r" in m.down


# Settings

def test_settings_round_trip(tmp_path):
    path = tmp_path / "new" / "settings.json"
    first = st.load(path)
    first.vocabulary = ["Zoë"]
    st.save(first, path)
    assert st.load(path) == first
    if sys.platform != "win32":
        assert os.stat(path).st_mode & 0o777 == 0o600


def test_settings_keep_what_is_readable():
    s, problems = st.decode({"max_minutes": 3, "hotkey": "nonsense", "unknown": 1, "styles": [{"name": "Mine"}], "fillers": [1]})
    assert (s.max_minutes, s.hotkey, s.styles[0]["name"], s.styles[0]["remove_fillers"]) == (3.0, "ctrl_r", "Mine", True)
    assert problems == ["hotkey", "fillers"]


def test_broken_settings_are_backed_up(tmp_path):
    path = tmp_path / "settings.json"
    path.write_text("broken")
    os.environ["MURMUR_HOME"] = str(tmp_path)
    try:
        assert st.load(path) == st.Settings()
    finally:
        del os.environ["MURMUR_HOME"]
    assert [p.read_text() for p in tmp_path.glob("settings.backup-*")] == ["broken"]


def test_byte_order_mark(tmp_path):
    path = tmp_path / "settings.json"
    path.write_text(json.dumps({"max_minutes": 2}), encoding="utf-8-sig")
    assert st.load(path).max_minutes == 2


# Long recordings

def test_split_cuts_in_silence():
    rng = np.random.default_rng(0)
    audio = rng.normal(0, 0.2, 100 * 1000).astype(np.float32)
    audio[50_000:50_500] = 0
    parts = split(audio, 1000)
    assert sum(map(len, parts)) == len(audio)
    assert 50_000 <= len(parts[0]) <= 50_500
    assert all(len(p) <= 60_000 for p in parts)
