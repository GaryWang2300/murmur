# Murmur for Windows and Linux

> **Experimental.** Nobody has used this on a real Windows or Linux computer yet. If you try it, please [open an issue](https://github.com/GaryWang2300/murmur/issues) and say what happened.

Hold a key, talk, and let go. Your words are cleaned up and put in the app you're using. It understands **English only**.

This is a simpler, separate version of the [Mac app](../README.md). It has no AI rewriting, voice editing, history, live words or noise filter.

## Set it up on Windows

1. Install [Python](https://www.python.org/downloads/) 3.11 or later.
2. On the [main page](https://github.com/GaryWang2300/murmur), click **Code**, then **Download ZIP**, and extract it.
3. Open the `windows-linux` folder, right-click an empty space, and choose **Open in Terminal**. Then run:

   ```powershell
   py -m venv .venv
   .venv\Scripts\pip install .
   .venv\Scripts\murmur
   ```

If your words don't arrive, check that **Let desktop apps access your microphone** is on in Settings, under Privacy & security, Microphone.

## Set it up on Linux

These steps are for Ubuntu and Debian. Other systems have the same tools under similar names.

1. Install the tools it needs:

   ```sh
   sudo apt install python3-venv python3-dev python3-tk build-essential libportaudio2 xclip xdotool wl-clipboard
   ```

2. Download the ZIP as above, open a terminal in the `windows-linux` folder, and run:

   ```sh
   python3 -m venv .venv
   .venv/bin/pip install .
   .venv/bin/murmur
   ```

**On Wayland,** which many newer systems use, apps can't watch for a talk key or paste for you. Instead:

1. In your system's keyboard settings, add a shortcut that runs the full path to `.venv/bin/murmur`, followed by `toggle`.
2. Press it to start talking, and again to stop.
3. Paste with Ctrl+V.

## Use it

The first time, it downloads a speech model of about 650 MB. Wait until the window says **Ready**.

| To | Do this |
|---|---|
| Dictate | Hold **Right Ctrl**, wait for "Listening", talk, then let go |
| Talk without holding | Tap Right Ctrl twice, and tap it again when you're done |
| Cancel | Press Esc |
| Start a new line | Say "new line" or "new paragraph" |
| Take back what you just said | Say "scratch that" |

Change the key, writing style and words in the window. Closing the window quits Murmur, so minimize it instead.

More options, such as styles for certain apps, are in `settings.json`. It's in `%APPDATA%\Murmur` on Windows and `~/.config/murmur` on Linux. Quit Murmur before you edit it.

## Privacy

- Speech becomes text on your computer. The internet is used only to download the model.
- The microphone is on only while you dictate. Sound and text are never saved.
- To paste, Murmur puts the text on your clipboard for a moment, then puts back what was there. On Windows it asks clipboard history to skip it. On Linux, a clipboard manager may keep a copy.

## Known limits

- On Windows, it can't type into apps that run as administrator.
- In terminals, the text is always typed as a single line, so a line break can't run a command.
- On Linux, if you've copied a picture, a file or formatted text, Murmur types the text instead of pasting it, so your copy isn't lost.

## Tests

```sh
pip install ".[test]"
python -m pytest             # quick checks
python -m pytest --speech    # also uses the speech model
```

GitHub also runs the whole app on Windows and Linux with a computer voice in place of the microphone. See `tests/e2e.py`.

## License

[MIT](../LICENSE). See [CREDITS](CREDITS.md) for the parts made by others.
