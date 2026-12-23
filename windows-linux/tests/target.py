"""A plain window standing in for someone's app. It keeps a file up to date with its text."""
import sys
import tkinter as tk
from pathlib import Path

root = tk.Tk()
root.title("Murmur test target")
root.geometry("520x260+40+40")
box = tk.Text(root)
box.pack()
out = Path(sys.argv[1])


def update():
    out.write_text(box.get("1.0", "end-1c"), encoding="utf-8")
    root.after(100, update)


root.lift()
root.after(300, box.focus_force)
update()
root.mainloop()
