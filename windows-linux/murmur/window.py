"""The settings window, and the small bar that shows when Murmur is listening."""
import sys
import tkinter as tk
from tkinter import font, ttk

from .settings import HOTKEYS

BACK, FIELD, LINE, TEXT, SOFT, ACCENT = "#17181C", "#24262C", "#3A3D46", "#F2F2F4", "#A9ADB8", "#FF7A59"
OFFSCREEN = -4000


class Bar:
    """Always open but off the screen when idle, because opening a window could take the focus from the app in use."""

    def __init__(self, root):
        self.w = tk.Toplevel(root, bg=LINE)
        self.w.overrideredirect(True)
        self.w.attributes("-topmost", True)
        self.w.geometry(f"+{OFFSCREEN}+{OFFSCREEN}")
        inner = tk.Frame(self.w, bg=BACK)
        inner.pack(padx=1, pady=1)
        self.dot = tk.Canvas(inner, width=12, height=12, bg=BACK, highlightthickness=0)
        self.circle = self.dot.create_oval(1, 1, 11, 11, fill=ACCENT, outline="")
        self.dot.pack(side="left", padx=(16, 9), pady=13)
        self.label = tk.Label(inner, bg=BACK, fg=TEXT)
        self.label.pack(side="left", padx=(0, 18))
        self.w.update_idletasks()
        if sys.platform == "win32":
            self._never_focus()

    def _never_focus(self):
        import ctypes
        from ctypes import wintypes as w

        u = ctypes.WinDLL("user32")
        u.GetParent.restype, u.GetParent.argtypes = w.HWND, [w.HWND]
        u.GetWindowLongPtrW.restype, u.GetWindowLongPtrW.argtypes = ctypes.c_ssize_t, [w.HWND, ctypes.c_int]
        u.SetWindowLongPtrW.restype, u.SetWindowLongPtrW.argtypes = ctypes.c_ssize_t, [w.HWND, ctypes.c_int, ctypes.c_ssize_t]
        window = u.GetParent(self.w.winfo_id())
        no_activate, tool_window = 0x08000000, 0x00000080
        u.SetWindowLongPtrW(window, -20, u.GetWindowLongPtrW(window, -20) | no_activate | tool_window)
        try:  # rounded corners, on Windows 11 only
            ctypes.WinDLL("dwmapi").DwmSetWindowAttribute(w.HWND(window), 33, ctypes.byref(ctypes.c_int(2)), 4)
        except OSError:
            pass

    def show(self, text, active=False):
        self.label.config(text=text)
        self.dot.itemconfig(self.circle, fill=ACCENT if active else SOFT)
        self.w.update_idletasks()
        x = (self.w.winfo_screenwidth() - self.w.winfo_reqwidth()) // 2
        self.w.geometry(f"+{x}+{self.w.winfo_screenheight() - self.w.winfo_reqheight() - 72}")

    def hide(self):
        self.w.geometry(f"+{OFFSCREEN}+{OFFSCREEN}")


class Window:
    def __init__(self, root, settings, on_change, note: str, listens: bool):
        self.root, self.s, self.on_change, self.waiting = root, settings, on_change, None
        root.title("Murmur")
        root.configure(bg=BACK)
        root.resizable(False, False)
        base = font.nametofont("TkDefaultFont")
        family = "Segoe UI" if sys.platform == "win32" else base.actual("family")
        for name in ("TkDefaultFont", "TkTextFont"):
            font.nametofont(name).configure(family=family, size=10)
        look = ttk.Style(root)
        look.theme_use("clam")
        look.configure(".", background=BACK, foreground=TEXT, bordercolor=LINE, lightcolor=FIELD, darkcolor=FIELD,
                       troughcolor=BACK, focuscolor=ACCENT, font=("TkDefaultFont"))
        look.configure("Soft.TLabel", foreground=SOFT)
        look.configure("Head.TLabel", font=(family, 15, "bold"))
        look.configure("TCombobox", fieldbackground=FIELD, background=FIELD, arrowcolor=TEXT, padding=5)
        look.map("TCombobox", fieldbackground=[("readonly", FIELD)], foreground=[("readonly", TEXT)],
                 selectbackground=[("readonly", FIELD)], selectforeground=[("readonly", TEXT)])
        look.configure("TCheckbutton", indicatorbackground=FIELD, indicatorforeground=BACK, padding=(0, 3))
        look.map("TCheckbutton", background=[("active", BACK)], indicatorbackground=[("selected", ACCENT)])
        root.option_add("*TCombobox*Listbox.background", FIELD)
        root.option_add("*TCombobox*Listbox.foreground", TEXT)

        f = ttk.Frame(root, padding=24)
        f.pack()
        ttk.Label(f, text="Murmur", style="Head.TLabel").pack(anchor="w")
        self.status = ttk.Label(f, text="Starting", wraplength=380)
        self.status.pack(anchor="w", pady=(4, 0))
        ttk.Label(f, text=note, style="Soft.TLabel", wraplength=380).pack(anchor="w", pady=(4, 14))

        if listens:
            self._choice(f, "Talk key", list(HOTKEYS.values()), HOTKEYS[settings.hotkey],
                         lambda v: self._set("hotkey", next(k for k, t in HOTKEYS.items() if t == v)))
        self._choice(f, "Writing style", [s["name"] for s in settings.styles], settings.default_style,
                     lambda v: self._set("default_style", v))
        if listens:
            self._check(f, "Tap the talk key twice to talk without holding", "double_tap_hands_free")
            self._check(f, "Type the text instead of pasting it", "always_type")
        self._check(f, "Add a space after the text", "trailing_space")
        self._check(f, "Show the bar while listening", "show_bar")

        self._lines(f, "Names and terms, one per line", "\n".join(settings.vocabulary),
                    lambda lines: self._set("vocabulary", lines))
        self._lines(f, "Words to swap, like: clod = Claude", "\n".join(f"{r['from']} = {r['to']}" for r in settings.replacements),
                    lambda lines: self._set("replacements", [
                        {"from": a.strip(), "to": b.strip()} for a, sign, b in (x.partition("=") for x in lines) if sign and a.strip()]))
        self._lines(f, "Try it here", "", None)
        ttk.Label(f, text="Closing this window quits Murmur. You can minimize it.", style="Soft.TLabel").pack(anchor="w", pady=(12, 0))
        root.update_idletasks()  # placed high, so all of it fits on a small laptop screen
        x = (root.winfo_screenwidth() - root.winfo_reqwidth()) // 2
        root.geometry(f"+{x}+{max(0, (root.winfo_screenheight() - root.winfo_reqheight() - 110) // 2)}")

    def _choice(self, parent, title, options, value, changed):
        row = ttk.Frame(parent)
        row.pack(fill="x", pady=(0, 8))
        ttk.Label(row, text=title).pack(side="left")
        box = ttk.Combobox(row, values=options, state="readonly", width=20)
        box.set(value)
        box.pack(side="right")
        box.bind("<<ComboboxSelected>>", lambda _: (changed(box.get()), box.selection_clear()))

    def _check(self, parent, title, name):
        v = tk.BooleanVar(self.root, getattr(self.s, name))
        box = ttk.Checkbutton(parent, text=title, variable=v, command=lambda: self._set(name, v.get()))
        box.variable = v  # Tk forgets it otherwise
        box.pack(anchor="w")

    def _lines(self, parent, title, value, changed):
        ttk.Label(parent, text=title).pack(anchor="w", pady=(12, 4))
        box = tk.Text(parent, width=1, height=2, bg=FIELD, fg=TEXT, insertbackground=TEXT, relief="flat", padx=8, pady=6, wrap="word",
                      highlightthickness=1, highlightbackground=LINE, highlightcolor=ACCENT, font="TkTextFont", undo=True)
        box.insert("1.0", value)
        box.pack(fill="x")
        box.edit_modified(False)
        if changed:
            def modified(_):
                if box.edit_modified():
                    box.edit_modified(False)
                    changed([x.strip() for x in box.get("1.0", "end").splitlines() if x.strip()])
            box.bind("<<Modified>>", modified)

    def _set(self, name, value):
        setattr(self.s, name, value)
        if self.waiting:
            self.root.after_cancel(self.waiting)
        self.waiting = self.root.after(400, self.flush)

    def flush(self):
        if self.waiting:
            self.root.after_cancel(self.waiting)
            self.waiting = None
            self.on_change()
