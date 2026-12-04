# Contributing

Thanks for wanting to help! However small it seems, it is welcome: a note
that Poltergeist works next to your window manager is worth as much here as a
patch.

There are a few ways to contribute:

- [Report a bug](#reporting-bugs), or how it gets along with
  [other tools and unusual windows](#what-we-would-most-like-to-hear-about)
- [Suggest a feature or an improvement](#discussing-features-and-improvements)
- [Send your own change](#landing-a-change) as a pull request. A bug you
  know how to fix can go straight here, with no issue first.

The rules for working in this repository — toolchain, commits, layout, and
the design rules the code and the UI follow — are in [AGENTS.md](AGENTS.md).
They are the same for people and for coding agents. This file covers what
only applies to people.

## What to expect

This is a spare-time project, so please be patient. Issues and pull requests
are read and answered when there is time, without a promise of when or of a
fix, and a slow answer says nothing about how welcome the contribution is.

In return, everyone taking part is asked to follow the
[code of conduct](CODE_OF_CONDUCT.md): in short, be respectful, and focus on
the work, not the person.

## Development

```sh
uv run scripts/dev.py check      # format check, lint, types, tests
uv run scripts/dev.py install    # build, sign, copy to /Applications
```

You need macOS 27, Xcode 27 and [uv](https://docs.astral.sh/uv/). The Xcode
Command Line Tools alone are enough to build, test and install, but not to
debug. `install` asks a running copy to quit first and starts it again
afterwards; a copy that was not running is left that way.

`check` covers the pure logic in `Sources/PoltergeistCore`, and what the app
does with preferences and the inspector's log. Nothing that touches a real
window is tested automatically, so try a change by hand before sending it.
The paths worth going through:

- a move and a resize of another app's window, from each corner;
- each press mode: none, press and hold, virtual;
- a gesture on a background window, with and without "Bring the window to
  the front";
- a gesture on Poltergeist's own settings or inspector window;
- quitting the app in the middle of a gesture: its end commands still run.

### In Xcode

Open the package with `xed .` (there is no Xcode project; `Package.swift` is
it). The **Poltergeist** scheme builds, tests (⌘U) and runs (⌘R) the app.
Quit the installed copy first: only one runs at a time.

Run from Xcode, Poltergeist can only move and resize its own windows. macOS
ties the permission to control other apps to the exact binary, and Xcode signs each
build differently, so a permission given to one build does not carry over to
the next. For everything else — the settings and inspector windows,
preferences, notifications, commands — Xcode's Run is the quickest loop. If
**Request Access…** added a Poltergeist entry with a terminal icon to
System Settings → Privacy & Security → Device Control and Data Access
(System & App Protection Override from macOS 27.3), remove it with **−**.

To debug gestures on other apps' windows, build a debug bundle signed with
your local certificate, which keeps the permission:

```sh
uv run scripts/dev.py bundle --debug
open build/Poltergeist.app
```

then attach from Xcode (Debug → Attach to Process → Poltergeist), or choose
`build/Poltergeist.app` as the target in Instruments. Quit the installed copy
first here too. Release builds (`bundle`, `install`) do not allow a debugger
to attach.

Xcode's toolbar reads *Running Poltergeist* while it is attached, and the
Debug navigator (⌘7) shows its threads. A breakpoint on a line that runs
when you choose **Settings…** from the menu bar icon is a quick way to see it
stop.

**Careful with breakpoints during a gesture with a press** (press and hold,
or virtual). While a press-and-hold gesture's keys are held, and while a
virtual-press gesture runs, Poltergeist covers every screen with an invisible window that catches clicks and scrolling. If the
app stops at a breakpoint then, that window stays up, and no app — Xcode
included — can be clicked until Poltergeist runs again. Get out with the
keyboard: ⌃⌘Y continues, ⌘. stops it (bring Xcode to the front with ⌘-Tab
first if needed). Gesture code is easier to debug on a gesture without a
press, or through the Inspector's detailed log.

## Reporting bugs

Open an [issue](https://github.com/mattias-arrelid/poltergeist/issues/new/choose);
the form asks for what is needed. Open the Inspector (menu bar icon →
Inspector…), reproduce the problem, and include:

- the version, copied from the bottom of the settings window;
- the Inspector's log, and what its "Window under pointer" section says about
  the window involved;
- the settings, copied with the Inspector's **Copy Settings** button (or the
  output of `Poltergeist --print-settings`);
- any other tool that manages windows on the machine, with its version.

Window titles appear in the log; replace any you would not want public.
Don't worry about getting it perfect: a rough report beats none, and
questions can follow.

A security problem is the one thing that doesn't belong in a public issue.
[SECURITY.md](SECURITY.md) says how to report it privately.

## What we would most like to hear about

- **Other window managers.** The press options were built against AeroSpace.
  Whether yabai, Amethyst and others accept a virtual press, and what they
  need besides, is unknown.
- **Apps whose windows misbehave**: ones that cannot be found under the
  pointer, refuse sizes, or lag behind the pointer.
- **More than one display**, in particular displays arranged above or to the
  left of the primary one.

## Discussing features and improvements

Ideas are welcome. A new feature or a change to how something behaves is best
started as an
[issue](https://github.com/mattias-arrelid/poltergeist/issues/new/choose), so
that whether and how can be talked through before anyone writes code. A
feature that arrives as a pull request without that conversation risks being
closed, which would be a waste of your work.

Improvements to what is already there are as welcome as fixes, and can go
straight to a pull request: a simplification that keeps the behaviour while
making the code easier to read, faster or better at handling errors. Some of
what looks roundabout is there because macOS or another app needed it; the
comment next to it, or "Rules that were learned the hard way" in
[AGENTS.md](AGENTS.md), usually says so. Where nothing says why, assume it
can be improved, and feel free to ask.

## Landing a change

Changes are welcome. To make good use of everyone's time, yours included,
here is what to think of when preparing one. A pull request that doesn't tick
every box is still welcome, but it tends to mean more work on both sides
before it can land.

In the change itself:

- **Small and about one thing.** A single fix is easy to review and easy to
  revert. Reformatting, renames and refactoring along the way make it harder
  to see what changed, so they are better off as their own pull request.
- **Checked by the tooling.** `uv run scripts/dev.py check` runs what CI
  runs: formatting, lint, types and tests. `uv run scripts/dev.py format`
  fixes the formatting.
- **Shown to work.** A change to how gestures behave comes with a test in
  `Tests/PoltergeistCoreTests` that fails without it, and has been tried by
  hand along the paths under [Development](#development). Say in the pull
  request what you tried, and on which macOS version.

Once it is open:

- **A title in [Conventional Commit](https://www.conventionalcommits.org/)
  form** (`fix: ...`). A pull request lands on `main` either squashed into
  one commit, which takes this title, or rebased with its commits as they
  are, so every commit message follows the same form too.
- **New commits rather than force-pushes** while it is being reviewed: the
  reviewer sees what changed since last time. Commits that only fix review
  comments never reach `main`: they are squashed away as the pull request
  lands. A draft is yours to rewrite as you like.
- **"Allow edits by maintainers" left on.** Small changes may be pushed to
  your branch before it lands, which saves you a round trip.

## Using AI

Use AI as much as you like to debug, write the change and draft the pull
request. The one condition is that a person is behind it:

- **You submit it.** You have read and understood what you send, and you
  tried it yourself. Pull requests and issues opened by an agent on its own
  are closed.
- **You speak as yourself.** The description and your replies in review are
  your own. AI that tidies your grammar or translates for you is fine; AI
  answering a reviewer's question for you is not.
- **Quote what you paste.** AI output worth showing goes in a quote block,
  marked as such, with your own comment on why it matters.

## What isn't flexible

Two things hold however a contribution arrives, to keep you and the project
out of trouble:

- **Nothing that identifies you or your machine** goes into a commit, issue
  or pull request: passwords, keys, window titles, the commands you have set
  up, paths under your home folder. Remove it first, from logs too. Example
  and test data is made up.
- **Contributions must be compatible with the project's licence**,
  [LICENSE](LICENSE): yours to give, and released under the same terms once
  they land.

## Releasing

There are no binary releases; the app is built from source. A release is a
version bump in `Resources/Info.plist` and a tag, made by the maintainer.
