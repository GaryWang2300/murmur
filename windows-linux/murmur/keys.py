"""Decides what a key press means. No system calls, so it can be tested directly."""

TAP_LIMIT, DOUBLE_TAP_WINDOW = 0.3, 0.4
MODIFIERS = {"ctrl_l", "ctrl_r", "alt_l", "alt_r", "shift_l", "shift_r", "cmd_l", "cmd_r"}
# A key release can go missing, for example when the screen locks. Older presses are then forgotten.
STALE_REPEAT, STALE_MODIFIER = 1.1, 5.0


class HotkeyMachine:
    """Outputs "start", "hands_free", "stop" and "cancel"."""

    def __init__(self, hotkey="ctrl_r", double_tap=True):
        self.hotkey, self.double_tap = hotkey, double_tap
        self.paused = False
        self.down: dict[str, float] = {}
        self.reset()

    def reset(self):
        self.active = self.held = self.hands_free = False
        self.since, self.last_tap = 0.0, None

    def handle(self, key: str, is_down: bool, now: float) -> list[str]:
        # Held keys are tracked even while paused, so they are still right afterward.
        last = self.down.get(key)
        if is_down:
            self.down[key] = now
        else:
            self.down.pop(key, None)
        if self.paused:
            return []
        if key == self.hotkey:
            if not is_down:
                return self._release(now)
            if last is not None and now - last < STALE_REPEAT:
                return []  # the keyboard repeating a held key
            return self._press(now)
        if is_down and self.active:
            # Ctrl+C with the talk key means copy, not dictation.
            if key == "esc" or (self.held and not self.hands_free):
                self.reset()
                return ["cancel"]
        return []

    def _press(self, now):
        if self.active:
            if self.held:
                return []
            self.reset()
            return ["stop"]
        if any(k in MODIFIERS and k != self.hotkey and now - t < STALE_MODIFIER for k, t in self.down.items()):
            return []  # part of a larger combination
        second = self.double_tap and self.last_tap is not None and now - self.last_tap <= DOUBLE_TAP_WINDOW
        self.active, self.held, self.hands_free = True, True, second
        self.since, self.last_tap = now, None
        return ["start", "hands_free"] if second else ["start"]

    def _release(self, now):
        if not (self.active and self.held):
            return []
        self.held = False
        if self.hands_free:
            return []
        quick = now - self.since < TAP_LIMIT
        self.reset()
        if quick:
            self.last_tap = now
            return ["cancel"]
        return ["stop"]


def name_of(key) -> str:
    """One name per key, because the systems disagree on what to call the left ones."""
    name = getattr(key, "name", None) or "other"
    return {"ctrl": "ctrl_l", "alt": "alt_l", "alt_gr": "alt_r", "shift": "shift_l", "cmd": "cmd_l"}.get(name, name)
