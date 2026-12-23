"""Settings, kept in one JSON file that only this user account needs to read."""
import json
import os
import sys
import time
from dataclasses import asdict, dataclass, field, fields
from pathlib import Path

HOTKEYS = {"ctrl_r": "Right Ctrl", "ctrl_l": "Left Ctrl"}

# Dictated line breaks could run commands here, so these apps always get a single typed line.
TERMINALS = [
    "windowsterminal.exe", "cmd.exe", "powershell.exe", "pwsh.exe", "conhost.exe", "openconsole.exe", "mintty.exe",
    "wezterm-gui.exe", "alacritty.exe", "gnome-terminal-server", "gnome-terminal", "org.gnome.ptyxis", "org.gnome.console",
    "kgx", "konsole", "org.kde.konsole", "xterm", "uxterm", "urxvt", "xfce4-terminal", "mate-terminal", "lxterminal",
    "qterminal", "tilix", "terminator", "st-256color", "kitty", "alacritty", "org.wezfurlong.wezterm", "foot",
    "com.mitchellh.ghostty",
]


@dataclass
class Style:
    name: str = "New style"
    remove_fillers: bool = True
    collapse_repeats: bool = True
    capitalization: str = "sentence"  # sentence, lowercase or asSpoken
    drop_final_period: bool = False
    single_line: bool = False


def _styles():
    return [
        asdict(Style("Natural")),
        asdict(Style("Casual message", capitalization="lowercase", drop_final_period=True)),
        asdict(Style("Terminal", single_line=True)),
        asdict(Style("Word for word", remove_fillers=False, collapse_repeats=False, capitalization="asSpoken")),
    ]


def _commands():
    return [
        {"enabled": True, "phrase": "new line", "action": "insert", "text": "\\n"},
        {"enabled": True, "phrase": "new paragraph", "action": "insert", "text": "\\n\\n"},
        {"enabled": True, "phrase": "scratch that", "action": "deleteSentence", "text": ""},
        {"enabled": False, "phrase": "press enter", "action": "pressReturn", "text": ""},
    ]


# What each list entry must look like. Missing parts are filled in from here.
BLANKS = {
    "styles": asdict(Style()),
    "commands": {"enabled": True, "phrase": "", "action": "insert", "text": ""},
    "replacements": {"from": "", "to": ""},
    "snippets": {"from": "", "to": ""},
    "app_styles": {"app": "", "style": ""},
}


@dataclass
class Settings:
    hotkey: str = "ctrl_r"
    double_tap_hands_free: bool = True
    default_style: str = "Natural"
    styles: list = field(default_factory=_styles)
    app_styles: list = field(default_factory=list)
    terminals: list = field(default_factory=lambda: list(TERMINALS))
    fillers: list = field(default_factory=lambda: ["um", "uh", "umm", "uhh", "erm"])
    vocabulary: list = field(default_factory=list)
    replacements: list = field(default_factory=list)
    snippets: list = field(default_factory=list)
    commands_enabled: bool = True
    commands: list = field(default_factory=_commands)
    show_bar: bool = True
    always_type: bool = False
    trailing_space: bool = False
    max_minutes: float = 5.0

    def style(self, name: str) -> Style | None:
        return next((Style(**s) for s in self.styles if s["name"] == name), None)

    def is_terminal(self, app: str) -> bool:
        return app.lower() in {t.lower() for t in self.terminals}

    def style_for(self, app: str) -> Style:
        chosen = next((s for r in self.app_styles if r["app"].lower() == app.lower() and (s := self.style(r["style"]))), None)
        if chosen is None and self.is_terminal(app):
            chosen = self.style("Terminal")
        chosen = chosen or self.style(self.default_style) or Style("Natural")
        if self.is_terminal(app):
            chosen.single_line = True  # even if the styles were changed
        return chosen


def decode(saved) -> tuple[Settings, list[str]]:
    """Unreadable entries fall back to defaults instead of losing the whole file."""
    result, problems = Settings(), []
    if not isinstance(saved, dict):
        return result, ["file"]
    for f in fields(Settings):
        if f.name not in saved:
            continue
        value, default = saved[f.name], getattr(result, f.name)
        try:
            setattr(result, f.name, _check(f.name, value, default))
        except (TypeError, ValueError):
            problems.append(f.name)
    return result, problems


def _check(name, value, default):
    if isinstance(default, float) and type(value) is int:
        value = float(value)
    if type(value) is not type(default):
        raise TypeError(name)
    if name == "hotkey" and value not in HOTKEYS or name == "max_minutes" and not 0 < value <= 30:
        raise ValueError(name)
    if not isinstance(value, list):
        return value
    if name not in BLANKS:
        if not all(isinstance(v, str) for v in value):
            raise TypeError(name)
        return value
    blank, out = BLANKS[name], []
    for item in value:
        full = blank | {k: v for k, v in item.items() if k in blank} if isinstance(item, dict) else None
        if full is None or any(type(full[k]) is not type(blank[k]) for k in blank):
            raise TypeError(name)
        out.append(full)
    if name == "styles" and not out:
        raise ValueError(name)
    return out


def folder() -> Path:
    if custom := os.environ.get("MURMUR_HOME"):
        return Path(custom)
    if sys.platform == "win32":
        return Path(os.environ.get("APPDATA") or Path.home() / "AppData/Roaming") / "Murmur"
    return Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "murmur"


def load(path: Path | None = None) -> Settings:
    path = path or folder() / "settings.json"
    try:
        data = path.read_bytes()
    except FileNotFoundError:
        settings = Settings()
        save(settings, path)
        return settings
    try:
        saved = json.loads(data.decode("utf-8-sig"))  # Notepad may add a byte order mark
    except ValueError:
        saved = None
    settings, problems = decode(saved)
    if problems:
        # Keep the original so nothing the user wrote is lost.
        path.with_name(f"settings.backup-{time.time_ns()}.json").write_bytes(data)
        log(f"settings problems: {', '.join(problems)}")
    return settings


def save(settings: Settings, path: Path | None = None) -> None:
    path = path or folder() / "settings.json"
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    temp = path.with_suffix(".tmp")
    with open(os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
        json.dump(asdict(settings), f, indent=2, ensure_ascii=False)
    os.replace(temp, path)


def log(message: str) -> None:
    """Never pass dictated text to this."""
    path = folder() / "murmur.log"
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    if path.exists() and path.stat().st_size > 1_000_000:
        path.unlink()
    with open(path, "a", encoding="utf-8") as f:
        f.write(f"{time.strftime('%Y-%m-%dT%H:%M:%S')} {message}\n")
