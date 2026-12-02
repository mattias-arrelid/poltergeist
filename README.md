<p align="center">
  <img src="Resources/AppIcon.svg" width="128" height="128" alt="The Poltergeist app icon">
</p>

# Poltergeist

Move and resize windows by simply moving your pointer while holding a few
modifier keys on your keyboard. No clicks, and no need to aim for the title
bar or the edges of the window. A small menu bar app for macOS 27 and later.

<p align="center">
  <img src="docs/demo.gif" width="800" alt="With fn and control held, moving the pointer moves a window; with option held as well, it resizes the window">
</p>

It is highly customisable, so that it can play along with other tools that
watch windows being moved and resized, such as tiling window managers. Every
gesture can pretend to be a real drag event, run shell commands when it begins
and ends, and announce itself to anyone listening.

The name: a poltergeist is a ghost that moves things without touching them.

## Install

Poltergeist is built from source. That needs macOS 27, Xcode 27 and
[uv](https://docs.astral.sh/uv/). Without Xcode, the Xcode Command Line Tools
(`xcode-select --install`) are enough to build it.

```sh
uv run scripts/dev.py install    # builds, signs, copies to /Applications
open /Applications/Poltergeist.app
```

The first build creates a self-signed certificate in a keychain of its own
(`~/Library/Keychains/poltergeist-signing.keychain-db`) and signs every build
with it. macOS ties permissions to the signature, so a stable one is what lets
it remember them across rebuilds. The certificate belongs to your user
account; nothing is installed system-wide. The keychain's password is the
same on every machine and written in `scripts/dev.py`, so that signing never
asks for one. It guards nothing but this certificate, which no other Mac
trusts.

### Uninstall

Quit Poltergeist from its menu bar icon, then:

```sh
rm -r /Applications/Poltergeist.app
defaults delete com.arrelid.poltergeist                  # its preferences
tccutil reset Accessibility com.arrelid.poltergeist      # the Accessibility entry
security delete-keychain ~/Library/Keychains/poltergeist-signing.keychain-db
```

If you turned on the macOS built-in move, that is a macOS setting and stays
on without the app. `defaults delete -g NSWindowShouldDragOnGesture` turns it
off again.

## Running

Poltergeist needs **Accessibility** access to move other apps' windows. It
never requests it by itself; you do, with the button at the top of the
settings window. The first click (**Request Access…**) brings up the macOS
dialog. After that the button reads **Open System Settings** and goes straight
to Privacy & Security → Accessibility. No restart is needed once access is
granted.

While access is missing, the settings window opens when the app starts, so
the button is in front of you.

The app lives in the menu bar. Click the icon for the menu; **⌥-click** it to
switch all gestures off or on (the icon is dimmed while they are off). Drag it
off the menu bar with ⌘ to hide it, and open the app again to get the
settings window back.

## Gestures

A gesture is a set of modifier keys and what they do to the window under the
pointer. You can have any number of them. There are three kinds:

- **Move** — Poltergeist moves the window.
- **Resize** — Poltergeist resizes the window. Two options decide how:
  - *The corner that follows the pointer*: the bottom-right one, or the one
    nearest the pointer when the gesture begins.
  - *The resize mode*, one of three. **Freely**: the opposite corner stays
    put. **Around the center**: the opposite side mirrors the pointer, so the
    center stays put. **Keeping the aspect ratio**: the opposite corner stays
    put, and width and height change together.
- **macOS built-in move** — macOS has a hidden setting for moving windows
  (`NSWindowShouldDragOnGesture`). When enabled, holding ⌃⌘ and pressing the
  mouse button or the trackpad moves the window under the pointer.
  Poltergeist delegates the move to macOS, but still runs any commands
  defined on the gesture, and posts notifications when the move begins and
  ends. It exists alongside Poltergeist's own move because other apps on
  the system, which you need to play ball with, might detect macOS's move
  where they do not detect ours. The gesture offers a button to turn
  the setting on; it takes effect in apps opened afterwards.

Several gestures can do the same thing with different options — one that
resizes freely and one that keeps the aspect ratio, say.

## Triggers

A gesture is triggered by its **keys**: any combination of fn, control,
option, command and shift. Out of the box there are two gestures: fn + control
moves, and fn + control + option resizes.

- The combination must match exactly. Holding one more key is a different
  combination.
- The gesture begins when the pointer first moves, not when the keys go down,
  so pressing keys one after another does not fire the combinations you pass
  through on the way. It ends when you release a key.
- If two enabled gestures have the same keys, the first in the list wins.
  Settings warns on both.
- You can switch gestures mid-flight. As long as you keep holding the keys
  you started with, adding and releasing other keys — or pressing and
  releasing — goes from one gesture to the next, any number of times, and
  they all act on the window you started with. Move with fn + control, add
  option to resize the same window, let go of option to move it again.

A move or resize gesture can also involve a **press** — the mouse button or
the trackpad held down. Poltergeist itself does not need one. But some other
tools running on the system only understand that a window is being moved or
resized when they can detect a press, and without one they put the window
back. Hence three modes:

| Press            | You do                               | Other apps see |
| ---------------- | ------------------------------------ | -------------- |
| None (default)   | Hold the keys, move the pointer      | No press       |
| Press and hold   | Hold the keys, press, drag           | A real press   |
| Virtual          | Hold the keys, move the pointer      | A synthetic press, held by Poltergeist |

For the last two, Poltergeist puts an invisible window over the screen while
the gesture's keys are held. The press lands on it, so the app under the
pointer never sees a click. While it is up, clicks and scrolling reach no
other app either.

A real press takes precedence over a virtual one. If the same keys move
with a virtual press and resize with press and hold, moving the pointer moves
the window, pressing in the middle of that resizes it, and releasing goes
back to moving.

If Poltergeist is killed in the middle of a virtual press, macOS may believe
the press is still held until your next real click.

## Bringing the window to the front

By default a gesture leaves the window where it is in the stack: you can move
a background window without activating it. Each move and resize gesture has a
switch, **Bring the window to the front**, that makes the window the focused
one when the gesture starts, as a click would.

Poltergeist itself does not need this either. But the tools that only
understand a move or resize when they can detect a press usually also expect
the window to be the focused one, as it would be after a real click. So the
switch turns on when you give a gesture a press. It is yours to turn off
again, or to turn on for a gesture without one.

## Commands

Every gesture can have any number of shell commands, each run either when the
gesture **begins** or when it **ends**, in the order listed.

- Commands run through `/bin/sh -c`, with `/opt/homebrew/bin` and
  `/usr/local/bin` added to `PATH`.
- They get the window and the gesture as environment variables (see the table
  under Notifications).
- Begin commands are waited for before the window starts following the
  pointer, so a command can prepare the window first. (Not for a macOS
  built-in move: macOS is already dragging.)
- A command is killed after 3 seconds, with everything it started. A program
  it deliberately leaves running in the background (`something &`) is not
  waited for, and lives on if the command itself finished in time.

### What a command is allowed to do

A command can do whatever Poltergeist can. You give Poltergeist the
Accessibility permission so that it can move windows, and that permission
lets an app control other apps: click, type, and read what is on screen.
macOS treats a command as part of the app that started it, so every command
has the permission too, and macOS does not ask you again.

This matters because the list of commands is an ordinary preference, and any
program running under your account can change it. An example of how that goes
wrong: you install a tool that turns out to be malicious. By itself it could
not type into your terminal or click "Allow" in a dialog; macOS would ask you
first. But it can quietly add a command to one of your gestures. The next
time you move a window, that command runs with Poltergeist's permission and
can do both.

So granting Poltergeist Accessibility grants it, in effect, to everything you
run. The same is true of any tool that runs commands you configure.
`--print-settings` (see Debugging) lists every gesture with its
commands, if you want to check that they are all yours. It cannot tell you
whether a program one of them calls has been replaced.

## Notifications

Every gesture also posts the distributed notification
`com.arrelid.poltergeist.gesture` when it begins and when it ends, whether or
not it has commands. This is the way in for your own apps and long-running
scripts. The notification's object is the gesture's keys (`fn+control`), so a
listener can subscribe to one gesture or to all of them.

Begin and end always come in pairs. A begin is only sent once a usable window
was found, and exactly one end follows — also when the gesture is disabled or
edited mid-flight, and when Poltergeist quits or is sent SIGTERM.

Notifications and commands carry the same fields, except that only commands
get the window's title:

| Notification `userInfo`     | Environment variable       | Example                          |
| --------------------------- | -------------------------- | -------------------------------- |
| `phase`                     | `POLTERGEIST_PHASE`        | `begin` / `end`                  |
| `operation`                 | `POLTERGEIST_OPERATION`    | `move` / `resize` / `nativeMove` |
| `modifiers`                 | `POLTERGEIST_MODIFIERS`    | `fn+control`                     |
| `pid`                       | `POLTERGEIST_PID`          | `1234`                           |
| `bundleID`                  | `POLTERGEIST_BUNDLE_ID`    | `com.apple.Safari`               |
| `windowID`                  | `POLTERGEIST_WINDOW_ID`    | `5678`                           |
| not sent                    | `POLTERGEIST_WINDOW_TITLE` | `Start Page`                     |
| `x`, `y`, `width`, `height` | `POLTERGEIST_X`, …         | frame, top-left origin           |

All values are strings. The bundle identifier, the window id and the title
are left out when unknown. `windowID` is the `CGWindowID`, the id AeroSpace,
yabai and other window managers use. `modifiers` is always in the order fn,
control, option, command, shift.

Distributed notifications can be read by any app running under your account,
and macOS otherwise wants a permission (Screen Recording or Accessibility)
before it tells an app the titles of other apps' windows. That is why the
title is not in the notification. A listener that has the permission can look
it up by `windowID`.

## Preferences

The settings window edits the same values as `defaults`, and changes made
with `defaults` are picked up live. Domain: `com.arrelid.poltergeist`.

| Key               | Type  | Default   | Meaning                           |
| ----------------- | ----- | --------- | --------------------------------- |
| `enabled`         | bool  | `true`    | Master switch                     |
| `showMenuBarIcon` | bool  | `true`    | Show the menu bar icon            |
| `showInDock`      | bool  | `false`   | Appear in the Dock and ⌘-Tab while a Poltergeist window is open |
| `gestures`        | array | see above | The gestures; one dictionary each |

Each gesture is a dictionary:

| Field                     | Default         | Value                                                 |
| ------------------------- | --------------- | ----------------------------------------------------- |
| `operation`               | (required)      | `move`, `resize` or `nativeMove`                      |
| `modifiers`               | (required)      | array of names, or one string such as `"fn+ctrl+opt"`; not needed for `nativeMove` |
| `enabled`                 | `true`          | bool                                                  |
| `press`                   | `none`          | `none`, `held` or `virtual`; move and resize only     |
| `bringToFront`            | on with a press | bool; move and resize only                            |
| `resizeFromNearestCorner` | `false`         | bool; resize only                                     |
| `resizeMode`              | `free`          | `free`, `symmetric` or `aspectRatio`; resize only     |
| `commands`                | none            | array of `{on=begin|end; run="shell command";}`       |

Modifier names: `fn` (`function`, `globe`), `control` (`ctrl`), `option`
(`opt`, `alt`), `command` (`cmd`), `shift`. Booleans can be written `1`/`0`,
`yes`/`no` or `true`/`false`. An entry that cannot be understood is skipped
and counted, never guessed at.

```sh
# Replace all gestures
defaults write com.arrelid.poltergeist gestures -array \
  '{operation=move; modifiers=(fn,control);}' \
  '{operation=resize; modifiers=(fn,control,option); resizeFromNearestCorner=1;}' \
  '{operation=resize; modifiers=(fn,control,command); resizeMode=aspectRatio;}'

# Add one (to an existing list; on a fresh install this starts from an empty one)
defaults write com.arrelid.poltergeist gestures -array-add \
  '{operation=resize; modifiers="cmd+shift"; resizeMode=symmetric;}'

# Run a command when a gesture begins
defaults write com.arrelid.poltergeist gestures -array-add \
  '{operation=move; modifiers=(fn,control,shift);
    commands=({on=begin; run="aerospace layout --window-id $POLTERGEIST_WINDOW_ID floating";});}'

# Back to the defaults
defaults delete com.arrelid.poltergeist gestures
```

### Example: AeroSpace

AeroSpace only accepts that a window is being moved or resized when there is
a press and the window is the focused one; otherwise it puts the window
straight back. So both gestures need a press (virtual or real) and to bring
the window to the front:

```sh
defaults write com.arrelid.poltergeist gestures -array \
  '{operation=move; modifiers=(fn,control); press=virtual; bringToFront=1;}' \
  '{operation=resize; modifiers=(fn,control,option); press=virtual; bringToFront=1;}'
```

AeroSpace then re-tiles live: windows swap places as you move one, and
neighbours resize along. Resize from the bottom-right corner (the default);
AeroSpace treats any change of a window's position as a move, and resizing
from another corner changes the position too.

## Debugging

The **Inspector** (menu bar icon → Inspector…) stays on top of other windows
and shows, live: the keys held and the gesture they select, the window under
the pointer, the gesture in progress with the frame asked for and the frame
the app actually took, and a log of signals sent, commands run (with exit
status, duration and error output) and the reason a gesture was ignored. A
**Detailed** switch adds every input and state change behind a gesture, and
**Copy** puts the whole log on the clipboard. **Copy Settings**, below the
log, copies the preferences as the app understands them: the same text as
`--print-settings` prints.

A command that fails — it exits with a status other than 0, is killed after
3 seconds, or cannot be started — is logged as an error, in red, with the
gesture it belongs to. Errors are kept while the Inspector is closed, and the
menu bar icon then carries a warning sign until you open it. **Errors only**
hides everything else in the log, and **Clear** then removes just the errors.

**System log** also sends the log to the macOS unified log, for as long as
Poltergeist runs, whether or not the Inspector stays open. It is off every
time Poltergeist starts, because the log contains window titles and your
commands, and the unified log is kept by macOS and included in diagnostic
reports. Read it with Console, or with:

```sh
log stream --level debug --predicate 'subsystem == "com.arrelid.poltergeist"'
```

From a terminal:

```sh
APP=/Applications/Poltergeist.app/Contents/MacOS/Poltergeist

$APP --print-settings           # the preferences as the app understands them
$APP --listen                   # every notification, one JSON object per line
$APP --test-signal fn+control   # send a gesture's begin and end without performing it
POLTERGEIST_DEBUG=1 $APP        # run the app with the inspector's log on stderr
POLTERGEIST_DEBUG=2 $APP        # the same, with the detailed log
```

The bottom of the settings window shows the version and the commit the app
was built from; click it to copy.

## Development

```sh
xed .                                # open the package in Xcode
uv run scripts/dev.py check          # format check, lint, types, tests
uv run scripts/dev.py test           # unit tests
uv run scripts/dev.py format         # format Swift and Python sources
uv run scripts/dev.py bundle         # build/Poltergeist.app, signed
uv run scripts/dev.py bundle --debug # the same, debug build a debugger may attach to
uv run scripts/dev.py render <dir>   # draw the app's windows into PNG files
uv run scripts/dev.py icon           # rasterise Resources/AppIcon.svg into AppIcon.icns
uv run scripts/dev.py setup-signing  # create the signing certificate (bundle does it too)
```

`Package.swift` is the only build definition; Xcode opens it as it is, and
there is no Xcode project to keep in step with it. `dev.py` works with Xcode
or with the Command Line Tools alone, whichever `xcode-select` points at.

- `Sources/PoltergeistCore` — pure logic: modifier parsing, gestures, the
  gesture state machine, geometry, the signal payload. Unit-tested, no AppKit.
- `Sources/Poltergeist` — the app: event monitors, Accessibility, signals,
  the settings and inspector windows.
- `Sources/AXPrivate` — the declaration of the one private function the app
  calls, `_AXUIElementGetWindow`.

`check` runs on every push and pull request, once with Xcode and once with
the Command Line Tools alone (`.github/workflows/check.yml`). GitHub's code
scanning (CodeQL) reads the sources on the same occasions
(`.github/workflows/codeql.yml`).

[CONTRIBUTING.md](CONTRIBUTING.md) covers trying changes, reporting bugs and
sending a change; [AGENTS.md](AGENTS.md) has the toolchain quirks and the
design rules worth knowing before changing anything. Everyone taking part is
asked to follow the [code of conduct](CODE_OF_CONDUCT.md), and a security
problem is reported privately, as [SECURITY.md](SECURITY.md) describes.

## Credits

Grabbing a window anywhere, without aiming for its title bar or edges, is an
old idea: on X11 desktops, holding a modifier key and dragging has moved and
resized windows for decades. On the Mac it has always taken a third-party app:

- **[Easy Move+Resize](https://github.com/dmarcotte/easy-move-resize)**, by
  Daniel Marcotte, brought the X11 behaviour over: a modifier plus a
  left-button drag moves, a modifier plus a right-button drag resizes.
- **[Hummingbird](https://github.com/finestructure/Hummingbird)**, by Sven A.
  Schmidt, grew out of it and dropped the click: hold the keys, move the
  pointer. Poltergeist takes this idea, and its default keys, from Hummingbird.
- **Zooom/2**, from CodeRage Software, did this years earlier and added edge
  snapping and auto-raise.
- **[BetterTouchTool](https://folivora.ai)** and
  **[Rectangle Pro](https://rectangleapp.com)** can do it too, as one feature
  among many.

Poltergeist is inspired by these apps, but written from scratch for the
current macOS frameworks. It shares no code with any of them.

## License

Apache License 2.0 — see [LICENSE](LICENSE).
