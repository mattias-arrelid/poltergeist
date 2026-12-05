<p align="center">
  <img src="Resources/AppIcon.svg" width="128" height="128" alt="The Poltergeist app icon">
</p>

# Poltergeist

Move and resize windows by holding a few modifier keys and moving the
pointer, from anywhere in the window: no aiming for the title bar or the
edges. A small menu bar app for macOS 27 and later.

<p align="center">
  <img src="docs/demo.gif" width="800" alt="With fn and control held, moving the pointer moves a window; with option held as well, it resizes the window">
</p>

## Install

Poltergeist is built from source. You need macOS 27, Xcode 27 (or just the
Command Line Tools) and [uv](https://docs.astral.sh/uv/).

```sh
uv run scripts/dev.py install    # builds, signs, copies to /Applications
open /Applications/Poltergeist.app
```

Then allow Poltergeist in **System Settings → Privacy & Security → Device
Control and Data Access** (from macOS 27.3: **System & App Protection
Override**). The button at the top of the settings window takes you there.

## Features

- **fn + control** moves the window under the pointer, **fn + control +
  option** resizes it. Change the keys, or add as many gestures as you like.
- Resize freely, around the center, or keeping the aspect ratio, from the
  bottom-right corner or the one nearest the pointer.
- Switch gestures mid-flight: add option to resize the window you were
  moving, let go to move it again.
- Plays along with tiling window managers such as AeroSpace: a gesture can
  bring the window to the front and hold a real or virtual press, so the
  window manager sees an ordinary drag.
- Run shell commands when a gesture begins or ends, and listen for its
  distributed notifications.
- ⌥-click the menu bar icon to temporarily disable all gestures.

### Commands

A command gets the window as environment variables. This one takes the window
out of AeroSpace's tiling, and puts it back the next time:

```sh
aerospace layout --window-id $POLTERGEIST_WINDOW_ID floating tiling
```

Commands run with Poltergeist's permission to control other apps. See
[docs/reference.md](docs/reference.md) for every variable, the notifications,
the `defaults` keys and the debugging tools.

## Contributing

Contributions are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) covers
building, trying changes and sending them; [AGENTS.md](AGENTS.md) has the
toolchain quirks and design rules.

## Credits

Inspired by [Easy Move+Resize](https://github.com/dmarcotte/easy-move-resize)
and [Hummingbird](https://github.com/finestructure/Hummingbird), whose
default keys it borrows. Written from scratch; it shares no code with either.

## License

Apache License 2.0 — see [LICENSE](LICENSE).
