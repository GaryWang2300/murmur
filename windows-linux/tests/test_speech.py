"""Uses the real speech model. Run with: python -m pytest tests/test_speech.py --speech"""
import time

import pytest

from murmur.audio import read_wav
from murmur.settings import Settings
from murmur.speech import SpeechEngine
from murmur.text import compose
from say import say

FILLER = "We walked along the river and talked about the weather, the garden and what to cook for dinner. "


@pytest.fixture(scope="module")
def engine():
    e = SpeechEngine()
    e.load(print)
    return e


def test_short(engine, tmp_path):
    raw = engine.transcribe(*read_wav(say("Please send the report to the team by Thursday. New line. Thank you.", str(tmp_path / "a.wav"))))
    print(raw)
    s = Settings()
    assert compose(raw, s, s.style("Natural")).text.rstrip(".") == "Please send the report to the team by Thursday.\nThank you"


def test_long(engine, tmp_path):
    words = "The first word is elephant. " + FILLER * 8 + "The middle word is telescope. " + FILLER * 8 + "The last word is umbrella."
    samples, rate = read_wav(say(words, str(tmp_path / "b.wav")))
    start = time.time()
    heard = engine.transcribe(samples, rate).lower()
    print(f"{len(samples) / rate:.0f}s clip heard in {time.time() - start:.1f}s")
    assert [w for w in ("elephant", "telescope", "umbrella") if w in heard] == ["elephant", "telescope", "umbrella"]
    assert heard.count("river") == 16
    assert len(samples) > 61 * rate  # long enough to be split
