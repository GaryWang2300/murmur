# Murmur

A Mac app that types what you say. Hold a key, talk, and let go. Your words are cleaned up and put in the app you're using.

Your voice is turned into text on your Mac. It is never sent anywhere or saved.

<img src="docs/bar.png" width="476" alt="Murmur's small bar in four styles, showing Listening and Writing">

## What it does

- Takes out "um", "uh" and repeated words, and adds capitals
- Shows your words in a small bar while you talk
- Uses a different writing style for each app, if you want
- Learns names and terms you add, and swaps words you choose
- Lets you change the keys, colors, sounds, size and place of the bar

It understands **English only**.

There is also an experimental, simpler [version for Windows and Linux](windows-linux/README.md).

To install it, see [How to set it up](#how-to-set-it-up). After that, see [How to use it](#how-to-use-it).

## Privacy

- Speech becomes text on your Mac. The speech model is downloaded from Hugging Face once, the first time.
- The microphone is on only while you dictate, unless you choose "Always ready".
- Sound is never saved. The text is kept in History for 7 days. You can change that or turn it off.
- Some options use Apple Intelligence to rewrite text, also on your Mac. They're off until you pick them.

## Known limits

- It has only been tested on one Apple silicon Mac with macOS 27.
- People talking near you can end up in the text.

## How to set it up

There is no ready-made download. You build it on your own Mac, which takes a few steps.

**You need:** a Mac with macOS 26 or later.

1. **Get Apple's build tools.** Install Xcode 26 or later from the App Store and open it once. Command Line Tools also work if they include a macOS 26 SDK.
2. **Download Murmur.** On this page, click **Code**, then **Download ZIP**, and open the ZIP.
3. **Build it.** In Terminal, type `cd ` with a space after it, drag the Murmur folder into the window and press Return. Then run:

   ```sh
   zsh install.sh
   ```

   This puts Murmur in Applications. It also makes a signing certificate that exists only on your Mac, in `~/Library/Application Support/Murmur Signing`, so macOS remembers the permissions you give it.
4. **Open Murmur** from Applications. Its icon is in the menu bar at the top of the screen, not in the Dock.
5. **Allow two permissions** in Murmur's settings, under General:
   - **Microphone**, to hear you while you dictate
   - **Accessibility**, to notice your key and paste the text
6. **Wait for the speech model.** The first time, it has to download. General shows when it's ready.

## How to use it

| To | Do this |
|---|---|
| Dictate | Hold **Right Option**, wait for the start sound, talk, then let go |
| Talk without holding | Tap Right Option twice, and tap it again when you're done |
| Cancel | Press Esc |
| Start a new line | Say "new line" or "new paragraph" |
| Take back what you just said | Say "scratch that" |

Click in the place you want the text to go before you start.

**Change things** from the menu bar icon:

- **Shortcuts:** pick another key, or turn on editing selected text by voice
- **Writing styles:** choose how each app's text should look
- **Words:** add names Murmur gets wrong
- **Commands and edits:** change what the spoken commands do
- **Look and sound:** change the bar and the sounds
- **History:** find old text, or choose how long it's kept

**To update,** download it again and repeat step 3. Your settings stay.

**To remove it,** quit Murmur, then delete it from Applications. Its settings and history are in `~/Library/Application Support/Murmur`.

## Tests

`./test.sh` builds Murmur and runs its checks.

## License

[MIT](LICENSE). See [Credits.txt](Credits.txt) for the parts made by others.
