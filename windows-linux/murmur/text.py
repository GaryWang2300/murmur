"""Turns recognized speech into the text to insert. Follows TextPipeline.swift in the Mac app, without the AI step."""
from dataclasses import dataclass

import regex

from .settings import Settings, Style

FLAGS = regex.IGNORECASE
NEWLINES = regex.compile(r"\r\n|[\n\r\v\f\x85\u2028\u2029]")


@dataclass
class Result:
    text: str
    press_return: bool = False


def compose(raw: str, settings: Settings, style: Style) -> Result:
    spoken = raw.strip()
    for s in settings.snippets:
        if s["from"] and _bare(s["from"]) == _bare(spoken):
            return Result(guard_lines(unescape(s["to"]), style))
    out = Result(spoken)
    # Fillers go first so a trailing "um" can't hide a command.
    if style.remove_fillers:
        out.text = remove_fillers(out.text, settings.fillers)
    if settings.commands_enabled:
        _apply_commands(out, settings.commands)
    if style.collapse_repeats:
        out.text = collapse_repeats(out.text)
    for r in settings.replacements:
        if r["from"]:
            out.text = replace_words(out.text, r["from"], unescape(r["to"]))
    out.text = _finish(tidy(out.text), settings, style)
    return out


def _finish(text: str, settings: Settings, style: Style) -> str:
    # Lines are joined before capitals are added, so a removed line break leaves no stray capital.
    t = guard_lines(tidy(text), style) if style.single_line else tidy(text)
    if style.capitalization == "sentence":
        t = capitalize_sentences(t)
    elif style.capitalization == "lowercase":
        t = t.lower()
    for word in settings.vocabulary:
        if word.strip():
            t = replace_words(t, word, word)
    for r in settings.replacements:
        if r["to"] and "\\" not in r["to"]:
            t = replace_words(t, r["to"], r["to"])
    if style.drop_final_period and t.endswith(".") and not t.endswith(".."):
        t = t[:-1]
    for s in settings.snippets:
        if s["from"]:
            t = replace_words(t, s["from"], unescape(s["to"]))
    return guard_lines(t, style)


def guard_lines(text: str, style: Style) -> str:
    """A newline can run a command in a terminal, so trailing ones are always removed."""
    if style.single_line:
        text = " ".join(p for p in (line.strip() for line in NEWLINES.split(text)) if p)
    return text.strip()


def _apply_commands(out: Result, commands: list[dict]) -> None:
    # Longest phrase first, so "new line please" wins over "new line".
    active = [c for c in commands if c["enabled"] and c["phrase"].strip()]
    for c in sorted(active, key=lambda c: -len(c["phrase"])):
        phrase = word_pattern(c["phrase"])
        if c["action"] == "insert":
            value = unescape(c["text"])
            if "\n" in value or "\t" in value:
                # "Add a new line to the file" is a sentence, not a command.
                not_a_noun = r"(?<!\b(?:a|the|this|each|every|another|any)[ \t])"
                out.text = _sub(out.text, rf"[ \t,]*{not_a_noun}{phrase}[ \t]*[,.;:!?]*[ \t]*", value)
            else:
                out.text = _sub(out.text, phrase, value)
        elif c["action"] == "deleteSentence":
            pattern = regex.compile(rf"[,.;:!?]*\s*{phrase}[,.;:!?]*\s*", FLAGS)
            while m := pattern.search(out.text):
                before = out.text[: m.start()]
                cut = max(before.rfind(ch) for ch in ".!?\n") + 1
                out.text = before[:cut] + (" " if cut else "") + out.text[m.end():]
        elif c["action"] == "pressReturn":
            if m := regex.search(rf"[ ,]*{phrase}[,.;:!?\s]*$", out.text, FLAGS):
                out.text = out.text[: m.start()]
                out.press_return = True


def remove_fillers(text: str, fillers: list[str]) -> str:
    words = [f.strip() for f in fillers if f.strip()]
    if not words:
        return text
    any_word = "(?:" + "|".join(map(word_pattern, words)) + ")"
    text = _sub(text, rf"[,]\s*{any_word}\s*(?=[.!?])", "")
    text = _sub(text, rf"[,]\s*{any_word}\s*[,]", ",")
    return _sub(text, rf"{any_word}[,]?\s*", "")


def collapse_repeats(text: str) -> str:
    # "had had" and "that that" are normal English.
    return regex.sub(r"\b(?!(?:had|that|very|really|no|bye)\b)([\p{L}']+)(?:\s+\1\b)+", r"\1", text, flags=FLAGS)


def capitalize_sentences(text: str) -> str:
    out, start, previous = [], True, " "
    for ch in text:
        if start and ch.isalpha():
            out.append(ch.upper())
            start = False
        else:
            if ch.isnumeric():
                start = False
            if ch == "\n" or (ch.isspace() and previous in ".!?"):
                start = True
            out.append(ch)
        previous = ch
    return "".join(out)


def tidy(text: str) -> str:
    text = _sub(text, r"[ \t]{2,}", " ")
    text = regex.sub(r"[ \t]+([,.;:!?])(?=\s|$)", r"\1", text)
    text = _sub(text, r"^[\s,;:]+", "")
    return _sub(text, r"[ \t]*\n[ \t]*", "\n").strip()


def word_pattern(phrase: str) -> str:
    return r"(?<![\p{L}\p{N}_])" + r"\s+".join(map(regex.escape, phrase.split())) + r"(?![\p{L}\p{N}_])"


def replace_words(text: str, old: str, new: str) -> str:
    return _sub(text, word_pattern(old), new)


def unescape(s: str) -> str:
    return s.replace("\\n", "\n").replace("\\t", "\t")


def _bare(s: str) -> str:
    return " ".join(regex.findall(r"[\p{L}\p{M}\p{N}]+", s.lower()))


def _sub(text: str, pattern: str, new: str) -> str:
    """The replacement is always literal, so symbols in someone's own words are safe."""
    return regex.sub(pattern, lambda _: new, text, flags=FLAGS)
