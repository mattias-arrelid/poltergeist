# Poltergeist reference

## Gestures

A gesture is a set of modifier keys (any of fn, control, option, command,
shift) and what they do to the window under the pointer:

- **Move** and **Resize** are done by Poltergeist. A resize follows the
  bottom-right corner or the one nearest the pointer, and resizes freely,
  around the center, or keeping the aspect ratio.
- **macOS built-in move** turns on macOS's hidden ⌃⌘-drag
  (`NSWindowShouldDragOnGesture`) and leaves the move to macOS, while still
  running the gesture's commands and notifications. Some apps detect macOS's
  move where they do not detect Poltergeist's.

The keys must match exactly; with two gestures on the same keys, the first
wins. A gesture begins when the pointer moves, and ends when a key comes up.
As long as the keys you started with stay held, other keys switch between
gestures, all on the same window.

Settings has two tabs: General, and Gestures, a list of the gestures with
the selected one's options beside it. The selected gesture opens with a small
animation of what it does: the keys and any press, the window moving or
resizing with the pointer, whether it comes to the front, and its begin and
end commands lighting up as they start. The inspector draws the gesture in
progress the same way, and afterwards plays the last one.

### Press and bringing to front

Some tools, tiling window managers among them, only accept that a window is
being dragged when the mouse button or trackpad is held and the window is
focused. For them a move or resize gesture can have a **press**:

| Press          | You do                          | Other apps see                         |
| -------------- | ------------------------------- | -------------------------------------- |
| None (default) | Hold the keys, move the pointer | No press                               |
| Press and hold | Hold the keys, press, drag      | A real press                           |
| Virtual        | Hold the keys, move the pointer | A synthetic press, held by Poltergeist |

With a press, an invisible window covers the screen — while the keys are
held for press and hold, while the gesture runs for virtual — so the press
never reaches the app underneath. **Bring the window to the
front** turns on with a press, and can be set separately.

For AeroSpace:

```sh
defaults write com.arrelid.poltergeist gestures -array \
  '{operation=move; modifiers=(fn,control); press=virtual; bringToFront=1;}' \
  '{operation=resize; modifiers=(fn,control,option); press=virtual; bringToFront=1;}'
```

Resize from the bottom-right corner: AeroSpace treats any change of position
as a move.

## Signals

Every gesture posts the distributed notification
`com.arrelid.poltergeist.gesture` when it begins and when it ends, with the
gesture's keys (`fn+control`) as its object. Begin and end always come in
pairs, also when Poltergeist quits mid-gesture.

A gesture can also run shell commands on begin or end, through `/bin/sh -c`
with `/opt/homebrew/bin` and `/usr/local/bin` on `PATH`. Begin commands are
waited for before the window moves, except in a macOS built-in move, where
macOS is already moving it and they run alongside; any command is killed
after 3 seconds.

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

Values are strings; unknown ones are left out. `windowID` is the
`CGWindowID` that AeroSpace and yabai use. The title is not in the
notification, which any app can read.

### Commands and permissions

Poltergeist moves and resizes other apps' windows through the Accessibility
API. System Settings lists the permission for it under **Privacy & Security →
Device Control and Data Access** on macOS 27.0 to 27.2, and under **Privacy &
Security → System & App Protection Override** from macOS 27.3. The settings
window names the one your Mac has.

From macOS 27.3 you choose how far the permission goes:

- **Override System Protections**: every app. Everything works.
- **Choose Apps**: the apps you pick, each set to **Always** or **Ask First**
  (macOS asks again every day). Gestures do nothing in other apps; the second
  one you try on the same app opens the settings window, which says how to add
  it. Poltergeist cannot make a virtual press, so a gesture with one runs
  without it, and AeroSpace puts a tiled window back when you let go.

To go from chosen apps to every app, remove Poltergeist from the list and add
it again. With either choice, macOS lists in the menu bar which apps
Poltergeist controlled, and when.

Commands run with that permission, and the list of
commands is an ordinary preference that any program running as you can
change. Granting Poltergeist the permission therefore grants it, in effect, to
everything you run. `--print-settings` lists every command, so you can check
they are all yours.

## Preferences

Domain `com.arrelid.poltergeist`. The settings window and `defaults` edit the
same values, and `defaults write` takes effect live.

| Key               | Type  | Default | Meaning                                       |
| ----------------- | ----- | ------- | --------------------------------------------- |
| `enabled`         | bool  | `true`  | `false` disables all gestures                 |
| `showMenuBarIcon` | bool  | `true`  | Show the menu bar icon                        |
| `showInDock`      | bool  | `false` | In the Dock and ⌘-Tab while a window is open  |
| `gestures`        | array | two     | fn+control moves, fn+control+option resizes   |

Each gesture is a dictionary:

| Field                     | Default         | Value                                                                              |
| ------------------------- | --------------- | ---------------------------------------------------------------------------------- |
| `operation`               | (required)      | `move`, `resize` or `nativeMove`                                                   |
| `modifiers`               | (required)      | array of names, or one string such as `"fn+ctrl+opt"`; not needed for `nativeMove` |
| `enabled`                 | `true`          | bool                                                                               |
| `press`                   | `none`          | `none`, `held` or `virtual`; move and resize only                                  |
| `bringToFront`            | on with a press | bool; move and resize only                                                         |
| `resizeFromNearestCorner` | `false`         | bool; resize only                                                                  |
| `resizeMode`              | `free`          | `free`, `symmetric` or `aspectRatio`; resize only                                  |
| `commands`                | none            | array of `{on=begin|end; run="shell command";}`                                    |

Modifier names: `fn` (`function`, `globe`), `control` (`ctrl`), `option`
(`opt`, `alt`), `command` (`cmd`), `shift`. Booleans can be `1`/`0`,
`yes`/`no` or `true`/`false`. An entry that cannot be understood is skipped,
and kept as it is when the settings window writes the list.

```sh
defaults write com.arrelid.poltergeist gestures -array-add \
  '{operation=move; modifiers=(fn,control,shift);
    commands=({on=begin; run="aerospace layout --window-id $POLTERGEIST_WINDOW_ID floating tiling";});}'
defaults delete com.arrelid.poltergeist gestures    # back to the defaults
```

To keep the settings with your dotfiles, export them, and import them on
another Mac (or after a reinstall). The export holds the keys above and
nothing else, every option written out, so a diff of two exports shows what
changed. `defaults import` replaces the whole domain, which also forgets
where the windows were; it takes effect live.

```sh
APP=/Applications/Poltergeist.app/Contents/MacOS/Poltergeist
$APP --export-settings > poltergeist.plist
defaults import com.arrelid.poltergeist poltergeist.plist
```

## Debugging

**Inspector** in the menu shows the keys held, the window under the
pointer, the gesture in progress and a log of signals and commands. The
window under the pointer comes from the window list, asking its app
nothing; **Ask its app** adds its title and what a gesture can do with it,
until Poltergeist quits, and macOS then shows Poltergeist as controlling
every app the pointer passes over. A failed
command, and a gesture macOS refuses for want of the permission, are logged
in red, and the menu bar icon carries a warning sign until you look.
While the permission is missing the icon carries the sign as well, and the
menu starts with **Permission Needed — Open Settings…**. **System log** also sends the log to the unified log until
Poltergeist quits (it contains window titles and commands):

```sh
log stream --level debug --predicate 'subsystem == "com.arrelid.poltergeist"'
```

From a terminal:

```sh
APP=/Applications/Poltergeist.app/Contents/MacOS/Poltergeist
$APP --print-settings           # the preferences as the app understands them, and what macOS says about the permissions
$APP --export-settings          # the preferences as a property list, every option written out
$APP --listen                   # every notification, one JSON object per line
$APP --test-signal fn+control   # send a gesture's begin and end; exit 1 if a command fails
POLTERGEIST_DEBUG=1 $APP        # the log on stderr (2: detailed)
```

## Signing and uninstalling

The first build creates a self-signed certificate in its own keychain,
`~/Library/Keychains/poltergeist-signing.keychain-db`, so that macOS keeps the
permission across rebuilds. Its password is in `scripts/dev.py`; it
guards nothing but that certificate, which no other Mac trusts.

To uninstall, quit Poltergeist, then:

```sh
rm -r /Applications/Poltergeist.app
defaults delete com.arrelid.poltergeist
tccutil reset Accessibility com.arrelid.poltergeist   # the permission, by its old name
tccutil reset PostEvent com.arrelid.poltergeist       # posting events, if granted on its own
security delete-keychain ~/Library/Keychains/poltergeist-signing.keychain-db
defaults delete -g NSWindowShouldDragOnGesture   # if you turned on macOS's move
```
