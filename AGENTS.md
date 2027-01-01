# Poltergeist

macOS 27.3+ menu bar app: modifier keys move and resize the window under the
pointer, with any number of gestures that emit begin/end signals. `README.md`
is kept short; `docs/reference.md` describes the behaviour. Its preferences
and signal tables are a public interface, which `ReferenceDocTests` holds to
`PreferenceKey`, `WindowGesture` and `GestureEvent`. `docs/permissions.md`
says how macOS answers about the permission, as measured, and what macOS 27.3
changed; read it before touching the permission, and update it when something
is measured.

## Commands

```sh
uv run scripts/dev.py check          # format check + lint + types + tests
uv run scripts/dev.py lint           # check, its first step: format check + lint + rules
uv run scripts/dev.py check-scripts  # check, its second: types and tests of scripts/
uv run scripts/dev.py build-tests    # build the unit tests without running them
uv run scripts/dev.py test           # unit tests
uv run scripts/dev.py format         # swift format + ruff format, in place
uv run scripts/dev.py bundle         # build + sign build/Poltergeist.app
uv run scripts/dev.py install        # bundle + copy to /Applications
uv run scripts/dev.py render <dir>   # draw the windows into PNG files
uv run scripts/dev.py icon           # rasterise AppIcon.svg into AppIcon.icns
uv run scripts/dev.py setup-signing  # create the signing identity (bundle does it too)
```

Go through `dev.py` rather than bare `swift build` / `swift test`: it
carries the toolchain workarounds below. Commit only after `check` exits 0,
and chain steps with `&&`, never `;`.

A rule a tool can check is checked by one, and its reason is in the message
it fails with, not here. The tools are the repository's own, which every
person and every agent goes through — `dev.py`, git hooks, CI — never one
agent's configuration:
- `check` runs swift-format (`.swift-format`: also no force unwraps, force
  casts or `try!`) and `scripts/rules.py`, the project's own rules as
  patterns (tests in `scripts/test_rules.py`). When a new rule can be told
  from the text of a line, it goes there.
- Git runs `.githooks` (every `dev.py` command sets `core.hooksPath`): the
  fast half of `check` before a commit, and a Conventional Commit message.
  CI checks the pull request's title the same way, as it becomes the commit
  on `main`.

## Layout

- `Sources/PoltergeistCore` — pure, unit-tested logic. Core makes no system
  calls, so its tests run anywhere: without a window server, without the
  permission, the same every time (`rules.py` checks its imports and
  calls). A system type Core would need
  (`AXError`) is converted in the app, into a Core type of its own
  (`AccessibilityFailure`). Anything that can be decided without touching a
  real window belongs here, with tests. `GestureEngine` makes every decision about
  gestures (observations in, effects out), built on `GestureTracker` (which
  gesture, flights) and `PressState` (virtual and real press). `FramePlan`
  decides what each update asks of the window (which corner, which calls,
  where to pin it after a refused size), and `WindowGesture.obstacle`
  whether a window allows the gesture at all. `ShellCommand`
  runs a gesture's commands; it is here, although it starts processes, so
  that its timeout and pipe handling are tested.
- `Sources/Poltergeist` — the app, AppKit throughout. `Kit` is what its
  windows are declared with (see UI rules). `GestureController` (main actor) turns
  `NSEvent`s and a timer into observations for `GestureEngine` and carries
  out the effects it answers with: the click shield, the virtual press, and
  `WindowDriver` (serial queue, latest-wins coalescing) → `AXWindow`
  (blocking Accessibility IPC) or `OwnWindow` (AppKit), and `Signals`
  (notification + commands). `Services` in `AppDelegate.swift` wires the
  long-lived objects together. `Permission` asks macOS about the permission
  and opens System Settings.
- `Sources/AXPrivate` — a C header: the declaration of the private
  Accessibility function the app calls (`_AXUIElementGetWindow`). The empty `AXPrivate.c` next to it is there because
  SwiftPM does not build a target without a source file.
- `Tests/PoltergeistCoreTests` — one file per source file or topic.
- `Tests/PoltergeistTests` — the little the app module decides without a
  window server: preferences in and out (`AppSettings`, against a domain of
  its own), the inspector's log, wording. A rule about gestures is not tested
  here; it belongs in Core.
- `scripts/dev.py` — every developer task. `scripts/test_dev.py` (pytest)
  tests what it decides and prints without building anything.

## Vocabulary

- A **gesture** (`WindowGesture`) is one configured set of keys and what they
  do. The type is not called `Gesture` or `Binding` because SwiftUI has both.
- A **press** is the mouse button or the trackpad held down. That is the one
  word for it in copy, docs, preferences and identifiers (`Press`,
  `requiresPress`, `catchesPress`, `VirtualPress`). "Mouse button" appears
  only where a press is being defined.
- The **pointer** is what moves on screen, whatever device moves it: a
  mouse, a trackpad, a tablet. Copy, docs and our own identifiers say
  "pointer", never "mouse" or "cursor". "Mouse" stays only in the definition
  of a press and in the names of system events and APIs (`mouseMoved`,
  `leftMouseDown`, `NSEvent.mouseLocation`).
- **The permission** is the one Poltergeist needs to move other apps'
  windows. The API behind it is Accessibility, and code, `tccutil` and
  comments about the API say so. What the user reads names the pane System
  Settings shows, which macOS has renamed before (`PermissionPane`, in Core):
  System & App Protection Override. Copy never sends the user to "Accessibility".
- The UI calls `nativeMove` "macOS built-in move". Names and sentences the
  windows build from a gesture or the system's state (titles, summaries,
  captions, the inspector's values) live in `DisplayNames.swift`, out of the
  views and tested; fixed labels stay in the views. Logs and command line
  output use the preference spellings (`WindowGesture.label`).
- `trace()` is the app's one log. It goes to the inspector while that is
  open, to stderr with `POLTERGEIST_DEBUG=1`, and to the macOS unified log
  while the inspector's **System log** switch is on. That switch is off at
  every launch and must stay so: the lines carry window titles and the
  user's commands, and the unified log outlives the app. `traceError()` is
  for what the user set up and went wrong (a command that failed, a gesture
  macOS refused for want of the permission): the inspector keeps those while
  it is closed too, and the menu bar icon carries a warning sign until the
  inspector is opened. Every refused gesture is an error (refused moves and
  resizes within one gesture are one). While the permission is missing the
  icon carries the warning sign too, and the menu's first item opens
  Settings. The settings window comes up by itself only at launch, without
  the permission, to say what is needed, and at the second
  gesture refused on the same app that is not one of the chosen apps, once
  the gesture is over, once per app per launch (`ChosenAppsOffer`, in
  Core). The first one says so in a message on screen (`Notice`).
  Every such refusal first asks macOS, which shows its own prompt
  for an app set to *Ask First*: nothing tells that app from one not
  chosen before the user answers. Any other refusal opens no window. `traceWarning()` is for what did not work and is not the user's to
  fix (an application that did not answer): kept and shown in orange, but
  not counted on the icon.
  A message passed to `trace()` or `traceDetail()` is evaluated only while
  the log goes somewhere, so it never does anything itself: act first, then
  trace the result. With `focus()` inside a `trace()`, windows were brought
  to the front only while the inspector was open.

## Toolchain

Xcode is the normal toolchain; the Command Line Tools alone are the
supported fallback, for machines and containers without Xcode. CI builds
with each, running `check`'s parts as steps of their own. GitHub's runner
image still runs macOS 27.0.1, older than the deployment target, so CI builds
the unit tests but does not run them (`check.yml` says what to undo when the
image catches up): run `check` before pushing. `dev.py` asks `xcode-select --print-path` (which honours
`DEVELOPER_DIR`) which one is selected, and turns its workarounds on only for
the Command Line Tools.

`Package.swift` is the one build definition: the Command Line Tools cannot
read an `.xcodeproj`, and two definitions drift. Xcode opens the package
itself (`xed .`). The executable has `Resources/Info.plist` linked into it, so a bare binary — as
Xcode runs it — has the app's bundle identifier, version and preferences
domain; `dev.py bundle` copies the same file into the app.

macOS ties the Accessibility grant to the binary Xcode runs, which Xcode signs
ad hoc, differently at every build: run from Xcode, the app can act only on
its own windows. To debug gestures on other apps' windows, build with
`dev.py bundle --debug` (the stable signature, plus `get-task-allow` so a
debugger may attach) and attach Xcode or Instruments to that.

The code has to build with the Command Line Tools too:

- XCTest is not in the Command Line Tools (`rules.py`): tests use Swift
  Testing. Nor are SwiftUI's macros, and the app has no SwiftUI at all
  (`rules.py`; UI rules say why): view state is in `@Observable` classes. With the Command Line Tools `dev.py test` passes the plugin,
  framework and library paths SwiftPM does not find by itself.
- Both Swift targets turn on `ExistentialAny` and `MemberImportVisibility`
  (`Package.swift`): write `any` for an existential, and import the module of
  every member a file uses (`Synchronization` for `Mutex` and `Atomic`).
- With the Command Line Tools and Swift 6.4.3 or older, `dev.py` prefers
  SwiftPM's deprecated native build system. With the default engine,
  rebuilds of unchanged sources took anything from 0.2 s to 28 s
  (swiftlang/swift-build #1861, non-deterministic toolchain lookup without
  Xcode). The fix is merged and on the 6.4.x and 6.5.x release branches, but
  in no release yet: 6.4.3 does not have it. A newer Swift gets the default
  engine by itself (`rebuilds_slowly` in `dev.py`). Once CI builds with such
  a release — six no-change `swift build --disable-sandbox` runs should all
  take under a second — require it with `swift-tools-version` in
  `Package.swift` and delete the preference.
- The sources also have to compile with Xcode 26 (Swift 6.2): CodeQL cannot
  watch a build on macOS 27 or with Xcode 27, so `codeql.yml` builds the
  Swift scan on `macos-26`. Only that job builds with it; when it fails and
  the checks pass, it is usually type inference Swift 6.2 needs spelled out.
  Move the scan back to the checks' image once CodeQL supports Xcode 27.
- `dev.py` passes `--disable-sandbox`: SwiftPM's sandbox cannot nest inside
  an agent's. `POLTERGEIST_SWIFTPM_SANDBOX=1` keeps it.
- The Command Line Tools have no `actool`, so the icon is a classic `.icns`,
  not an Icon Composer `.icon`. It is rasterised from `Resources/AppIcon.svg`
  by `dev.py icon` and committed. Keep the SVG to plain shapes and gradients.
- `swift format` does formatting and lint. The `rules` dictionary in
  `.swift-format` replaces the default rule set rather than merging with it,
  so the file lists every rule.
- Signing uses a self-signed identity in its own keychain, created on first
  build. The stable signature is what keeps the Accessibility grant across
  rebuilds; never fall back to ad hoc silently.

## Checking changes without a screen

- `dev.py render <dir>` writes `settings-general.png`,
  `settings-gestures.png`, `settings-selected-later.png` (a gesture selected
  after the first layout, as a user does it),
  `settings-permission-needed.png` (both tabs as without the permission),
  `settings-chosen-apps.png` (allowed for chosen apps, after a gesture on
  one that is not), `settings-gesture-warnings.png` (a gesture with two
  warnings), `notice.png` (the message at the first such gesture),
  `inspector.png`, `inspector-empty.png`, `status-icons.png` (the menu
  bar icon, enlarged, without and with the warning sign) and
  `gesture-diagrams.png` (each kind of gesture's demo at moments through
  it), using the preferences of the
  account it runs under. Look at them after every layout change. A good
  render is necessary, not sufficient: some layout bugs only show in a live
  window.
- `--print-settings`, `--export-settings`, `--listen` and
  `--test-signal <keys>` exercise preferences, notifications and commands
  headlessly. `POLTERGEIST_DEBUG=1` sends the log to stderr.
- `--print-settings` is a report, for people and bug reports;
  `--export-settings` is the preferences domain as a property list, every
  option written out, for `defaults import`. The export carries no version
  of its own: it is the domain, and the domain has none (no backwards
  compatibility). Should one ever be needed, none means the first.
- The app refuses to start while another copy with the same bundle
  identifier is running, and the bare binary has it too (from the embedded
  `Info.plist`). While the user's copy runs, `render`, `--version` and
  `--print-settings` show that a build starts; the app itself does not.
- Event monitors, Accessibility, the click shield and the status item cannot
  be exercised from an agent sandbox; say so rather than claim they work.

## Rules that were learned the hard way

**Decisions belong in the engine.** The controller decides nothing: no
matching of keys to gestures, no "should the shield be up". A bug in gesture
behaviour is reproduced first as a `GestureEngineTests` sequence — the
detailed log of a session (Inspector → Detailed → Copy) reads almost line for
line as one — and fixed in Core.

**No magic numbers.** A value the system defines is written by the name the
system gives it (`AXError.apiDisabled`, `kAXPositionAttribute`), never as
its number or string (`rules.py` catches AXError numbers and `"AX…"`
strings). Where Core cannot import the name, the conversion is done in the
app, where it can, or Core names it with a comment saying which system value
it is. Where the SDK has no name for a value (`AXFullScreen`,
`AXEnhancedUserInterface`), it gets a named constant of our own, with a
comment saying the SDK has none. A C global that Swift 6 calls
not concurrency-safe is still used by name, through `@preconcurrency
import` in the one file that needs it.

**Threads and Accessibility**

- Never make Accessibility calls about our own process off the main thread.
  For other apps an AX call is IPC; for our own pid it runs AppKit and SwiftUI
  code in place, which traps off-main. The window server says whose
  window it is before anything is asked (`WindowsUnderPointer.own`), and
  `AXWindow.find` never touches AX for our own windows.
- A window's `CGWindowID` comes from the private `_AXUIElementGetWindow`
  (declared in `Sources/AXPrivate`, in C, so that Swift calls it with the C
  calling convention), as in every other window manager; the public API has
  no way to get it. The others are tccd's, below.
- Whether the permission is granted now is asked of tccd, with the private
  `TCCAccessCheckAuditToken` (`Permission.isGranted`), looked up at run time
  with `dlsym` and called through a `@convention(c)` type, so that the app
  still starts if it is gone and falls back on the public check with every
  application as its target. `AXIsProcessTrusted()` also says yes where only
  some applications are allowed, and answers from a cache in this process which System Settings refreshes
  before tccd has written the change, and `tccutil reset` not at all: it
  said yes for a whole run in which every call was refused. The status is
  re-read when tccd posts the undocumented Darwin notification
  `com.apple.tcc.access.changed`, after every change to any permission,
  and every 2 s while a window is open (`SystemStatus.poll`), in case it
  does not come.
  Posting events is asked of tccd too, as allowed by the Accessibility
  grant or by an entry of its own: the grant covers it (and Input
  Monitoring, which Poltergeist does not need: the key monitors work
  without it, also under a grant for chosen apps), and with no entry of its own tccd says no to the service while
  `CGPreflight…Access()` rightly says yes. Those two answer from a cache in
  this process as well, and kept saying yes after the grant was revoked.
- An application is asked only through `Permission.application(_:)`
  (`rules.py`), which makes its element or says why it may not be asked:
  - Nothing while the permission is missing (`Permission.lastKnownGrant`): an
    application asked then goes on refusing after the grant, until
    Poltergeist restarts.
  - Under a grant for chosen apps (`PermissionGrant.chosenApps`, in Core:
    tccd says no to the permission, and Poltergeist is in the list) only
    one that `AXIsProcessTrustedWithOptions` with it as the target says is
    chosen: one not chosen refuses, or under *Ask First* asks the user in
    mid-gesture. That check is current. A process without a bundle
    identifier cannot be chosen.
- Beyond that gate, make the Accessibility call and read its `AXError`
  (`AccessibilityFailure`, in Core): the check is advisory, and only the
  answer to the call is the last word.
  `AXIsProcessTrusted()` is not asked at all: while Poltergeist is not
  trusted, asking it adds Poltergeist to the list in System Settings. A
  refused move or resize is logged once per gesture, and the gesture goes on.
- While a flight runs on another app's window, that app's
  `AXEnhancedUserInterface` is off if it was on (`EnhancedUserInterface`),
  and back on after the end commands of its last gesture (`.flightOver`),
  not between its gestures. Chromium and Electron apps draw frames set
  through Accessibility slowly while it is on, and apps animate them: on
  between a move and a resize, Safari slid into the tile AeroSpace put it
  back in, and AeroSpace took the slide for a drag. It is turned off before
  the begin commands: AeroSpace turns it back on after its own frame changes
  when it finds it on.
- Gestures on our own windows go through AppKit (`OwnWindow`), found on the
  main thread at gesture begin and updated with `DispatchQueue.main.async`.
- An application that does not answer must not hold a gesture up. Every
  Accessibility call has the 0.5 s timeout, set once for the process on the
  system-wide element (`AXWindow.limitMessaging`); a window's frame, title
  and full screen state are read in one round trip; and once a call goes unanswered, the rest of that update is
  skipped and the application left alone for 250 ms. The unanswered pointer
  is asked for again after that, unless a newer one came: it may be the
  gesture's last. The quiet holds up only its own gesture's updates.
- The inspector asks no application about the window under the pointer
  unless its **Ask its app** switch is on (off at every launch): it shows
  what the window server says (`AXWindow.listed`). Every application
  asked shows in the menu bar as controlled by Poltergeist, and under a
  grant for chosen apps a hover would ask apps not chosen. Only a gesture
  asks, and only the window it acts on.
- Keep the main thread quiet at pointer rate. Mouse events arrive ~100×/s. The
  inspector has one view per section, a 20 Hz pointer readout, takes its log
  lines in batches (every 50 ms at most), and is not fed while the run loop is
  tracking a menu. The driver tells it how a gesture is going 30 times a
  second at most (`reportInterval`), the last update always included: each
  report reads the frame back from the application, a round trip the
  gesture waits for, and one per update made moving a slow app's window
  crawl while the inspector was open.
- The pointer's movement is listened for only while it can matter
  (`GestureEngine.needsPointer`): with a gesture's keys held, during a press
  of ours, or while the inspector is open. Keys and presses always are. The
  first movement after the keys arrives in time, also for a quick drag.
- The pointer is not tracked while the menu bar icon's menu is open:
  `GestureController.setSuspended` removes the event monitors when the menu
  opens and puts them back when it has closed. A global mouse-moved monitor
  has every pointer movement delivered to this process a second time, on the
  event queue the menu's tracking loop reads from, and that made the menu
  sluggish: its hover highlight skipped movements. No gesture can be meant
  while the menu is open anyway.

**Gestures**

- Gestures begin on pointer movement only, never on a key event; otherwise
  pressing fn → control → option fires the fn+control gesture on the way.
- Begin and end signals always come in pairs. Anything that can cut a gesture
  short goes through `WindowDriver.end()` / `endAndWait()`; quitting and
  SIGTERM/SIGINT are routed through `applicationWillTerminate`.
- Aspect-ratio resizing projects the drag vector onto the window's diagonal.
  "The larger of the two per-axis factors" ignores a purely horizontal or
  vertical shrink.
- A **flight** is everything the user does without letting go of the keys
  they started with: it lasts while the first gesture's keys all stay held,
  whatever other keys or presses come and go. Every gesture in a flight acts
  on the window the flight began with (`GestureTracker` emits
  `.beginOnSameWindow`, `WindowDriver` keeps the window). No lookup: by then
  the pointer can be outside the window, and right after a move a lookup can
  fail.
- The window under the pointer is the one a press there would reach, which
  only the window server knows (`WindowServer`,
  `NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`): a window can
  cover a point and let presses through, as overlays do, so it is not worked
  out from the window list's frames. The same way under every kind of grant,
  with the shield up or not. How far down to look is `WindowsUnderPointer`'s
  (Core).
- The Accessibility window is then matched by `CGWindowID`, not by frame.
  While a window moves, the window server and the app disagree about its
  position for a moment.
- A gesture on a sheet acts on the window it belongs to. A sheet is a child
  of that window, not one of the app's windows; it says it can be moved and
  answers that it was, but only its window moves, and takes it along.
- Press-and-hold gestures follow the keys during the press, as click-free
  ones do without one: another key is another gesture. The keys held when
  the press began only decide whether the press is ours at all (keys going
  down in the middle of an ordinary drag start nothing). While such a press
  lasts the shield stays up (`GestureTracker.holdsPress`).
- A native move is decided by the keys held at the press, begins on the first
  drag movement, and lasts until the release even if the keys come up first.
  Poltergeist never sets the frame during one.

**Press, click shield, bringing to front**

- `ClickShield` is a set of invisible, non-activating panels over every
  screen. It is up while the keys of a press-and-hold gesture are held (the
  press can come at any moment) and while any gesture with a press runs. The
  press — real or virtual — lands on it. There is no event tap.
- Under a grant for chosen apps the virtual press does not arrive, posted
  anywhere: the HID tap, which sets the global button state AeroSpace reads,
  refuses a chosen-apps sender, and the paths that would admit it do not set
  that state (`docs/permissions.md`). The gesture runs without it
  (`WindowGesture.runnable`).
- The virtual press is never posted while tccd says the permission is
  missing: posting an event then puts up macOS's "would like to control this
  Mac" dialog and adds Poltergeist to the list. The press waits, and is
  dropped when the window lookup is refused.
- The virtual press is posted only once the window server confirms the shield
  is frontmost under the pointer, so it cannot click an app. It is tried at
  the gesture's begin, then on each tick (not on every event too: each try
  asks the window server on the main thread); a wait of over 100 ms is logged
  once, with whose window is in the way. VoiceOver needs no exception: its
  overlay lets presses through, and over its caption panel the press waits.
  The release is always posted. A virtual press is only for a gesture that
  has a window: when the driver finds none, it says so
  (`WindowDriver.Event.noWindow`), and the engine drops the press, posted or
  not (`foundNoWindow`). Our synthetic events carry a tag and are ignored by
  our own monitors.
- A real press takes precedence over a virtual one: pressing during a
  virtual-press gesture hands over to the press-and-hold gesture on the same
  keys, or ends the gesture if there is none. All of what is known about the
  two presses, and the rules for telling them apart, is in `PressState`
  (Core, unit-tested): macOS sends no `leftMouseDown` for a real press while
  the virtual one is held and reports the button as down either way; the
  real press shows only as `leftMouseDragged` instead of `mouseMoved`; drags
  arriving before our own tagged press comes back are leftovers and ignored;
  at a handover the virtual press is not released.
- A press that landed on the shield is seen out by the shield: it stays up
  until the release, also when the gesture is over (keys released first, or
  a real press that took over from the virtual one and found no gesture).
- While the shield is up a 60 Hz `tick()` also drives the gesture, because
  which mouse events an inactive app's window receives is not dependable. It
  acts on the keys of the last event; when the system has reported no keys
  at all for 1 s it stands down (`StandDown`, in Core), so a stuck shield
  cannot leave the screen unclickable.
- Bringing a window to the front takes AXMain, AXRaise, the app's
  `AXFrontmost` and `NSRunningApplication.activate()`, then a wait of up to
  250 ms. `activate()` alone is declined when called from a background agent.

**Preferences**

- Never write values back while reloading, or the user's `defaults write`
  input is replaced by our normalised form. `reload()` assigns only what
  changed; reassigning identical gestures rebuilds rows and steals focus.
- `defaults write` dictionaries hold only strings, so booleans are parsed
  leniently.
- Empty commands survive the round trip (they are rows being typed into) but
  are never run.
- No backwards compatibility: when a key or value is renamed, the old
  spelling is dropped.
- The global domain (`NSWindowShouldDragOnGesture`) is read and written with
  `CFPreferences*`.

**App shell**

- The menu bar icon is an `NSStatusItem` whose menu macOS opens and tracks
  itself (`item.menu`), in a plain `NSApplication` (`rules.py` says why).
- At a click on the menu bar icon, ⌥ is read from
  `CGEventSource.flagsState(.combinedSessionState)` only: read while that
  click is being handled, `NSEvent.modifierFlags` lagged by one event. Read
  from a timer it does not lag: measured, in a windowless menu bar app with
  another app in front, the two agreed at every key change. That is why the
  gesture controller's `tick()` may consult both.
- The app needs a main menu even though it is never shown: ⌘Q, ⌘W, ⌘, and
  copy/paste in text fields are its key equivalents.
- Never ask macOS for the permission at launch. macOS shows no dialog for it.
  While Poltergeist is not in the list (`Permission.isListed`, from tccd) the
  settings button asks and opens the pane: asking is what puts Poltergeist
  under + ▸ Recently Requested. Once in the list, it only opens the pane
  (`PermissionStep`, in Core).
- Everything the app asks macOS about the permission is in
  `Permission.swift` (`rules.py`).
- With `showInDock`, the app is `.regular` only while one of its windows is
  open. Report "open" before bringing the window forward. Switched off with
  a window open, it stays `.regular` until the last one closes: becoming an
  agent deactivates the app and drops the window behind the one before.

## UI rules

The settings and inspector windows are AppKit, built from the system's
controls and laid out by Auto Layout. They are the app's one
surface, at the system's own sizes, as System Settings has them: 13 pt body
text, nothing smaller than a row's description (`.subheadline`, 11 pt),
controls at their regular size (`rules.py`; a row's switch is the one
exception, at the size System Settings has it). Room comes from the window's
width and spacing, not from smaller text.

- No SwiftUI (`rules.py`). It was the windows' toolkit until every update
  of a window proved to advance that window's whole view graph and lay it
  out again, whatever changed (the demo's measurements are below). The
  windows are declared with the kit, `Sources/Poltergeist/Kit`: stacks
  (`HStack`, `VStack`), a `Form` of `Section`s of `Row`s as System Settings
  sets them out, the system's controls bound to the model (`Bound`), and
  `observe`, which runs a closure again when something it read of an
  `@Observable` object has changed. Nothing is diffed and nothing is
  rebuilt: a view is made once, and a change costs what the views that
  show it cost. Rows that come and go are `Rows` (made again only when the
  items are other ones) or `.visible { }`. A view made for one gesture
  reads it by id through `GesturesModel`.
- The kit is Peka's (`../peka/Sources/Peka/Kit`), file for file, with the
  log (`LogView`): change both, until they are one package. `Label()` and
  the like with no arguments make the superclass's view, not the kit's:
  give an argument or `frame:`. A control with a fixed width (`fixedWidth`)
  in a stack that is held to its parent's width pins that width: put a
  `Spacer` beside it.

- Settings is a window of two tabs in its toolbar (`HostedWindow` with
  tabs, an `NSTabViewController`), of one size, so that switching tabs
  never resizes it. **General**
  is a `Form`: the permission, how the app shows itself, the way to
  the inspector. While the permission is missing, Gestures says so too,
  with the same button. **Gestures** is a list with + and − under it and the
  selected gesture's editor beside it, as a Mac settings window lists
  accounts or rules: an `NSTableView` (`GestureList`), rows that can be dragged
  into order (where gestures clash the first fires), switched on and off
  and deleted with ⌫, and a sign with what to do when there is nothing to
  show (`Unavailable`). The editor is made anew for another gesture. Reach for the
  system's component for a job before building one.
- The editor is a `Form` of rows, in sections:
  the preview, the options, what needs attention, the commands. An
  explanation goes with the row it explains, as its
  description under its title (as System Settings and planchette have it), and reads the same whatever the
  row is set to. A section footer is only for what concerns the whole
  section. A control too wide to sit beside its label (the preview, the action,
  the keys) goes under it, at the left (`Row(_:description:under:)`), not wrapped to
  the right edge. A control beside a described title is centred against
  title and description together: level with the title it looks adrift
  beside a long description.
- A form row never changes height. Whatever appears and disappears (a
  resize option, the warnings) is its own row, present or absent, and never
  above the rows being used: the warnings come after the options, as keys
  clicked make them come and go. They share one row (the kit's
  `Warnings.swift`), each with the button that settles it, and only their
  sign is coloured. (Was: a row each, in orange throughout; several looked
  unrelated.) (A list row may grow: a gesture's summary
  is shown in full.)
- The gesture editor's rows follow one order: the preview (its diagram); what
  (action); how (keys, press); bring to front; resize options; warnings;
  commands.
- A gesture is drawn in one place, `GestureDiagram`, from a `GestureScene`
  (Core): in Settings the selected gesture's `GestureDemo`, in the inspector
  the gesture in progress (`GestureScene.live`), or else the last one's demo.
  What the demo shows (the timeline, the geometry, when the window comes to
  the front) is decided in Core, with `ResizeGeometry`, and tested, down to
  what the windows are drawn with (`GestureScene.marks`) and how lit each
  cap is (`GestureScene.lit`); the views only draw. `GestureDiagram` hands
  a layout its two parts, the keys (`GestureKeys`: keys, press and
  commands) and the windows, which play the content on one clock, so that
  they stay in step: stacked in the inspector, the keys under the Preview
  row's description in Settings. The drawing of the windows is the one
  fixed size in the app's windows.
- A demo is played by Core Animation, never by the app
  (`GestureLayers.swift`): one round is handed over as keyframes and the
  render server plays it, so the app does nothing while it plays. The
  windows are shape layers, one per mark; a key cap is its shape, the tint
  over it and its label twice, unlit and lit, and only their opacities
  are played (`GestureKeysView`). Played by a SwiftUI `TimelineView` at 30
  frames a second, the preview kept a fifth of a core busy (measured:
  18–21% with Settings open, and as much after it was closed, as it kept
  its views; 0.1–0.5% played by Core Animation, and WindowServer no
  busier). Anything that moves on its own in these windows goes the same
  way (the list's highlight of a clash too). Layers taken out of a window
  stop playing: a tab shown again restarts its preview
  (`GestureSettingsView.viewDidMoveToWindow`).
- A demo plays from when it came into view (a gesture selected or switched
  on, the tab or window opened, the last gesture ended). It is never
  paused: it costs the app nothing while it plays, also in a window that
  is closed or covered, and while a gesture runs. Without motion (Reduce
  Motion, `render`) it shows its still. Only the windows are ever
  scaled, never the keys' text. The gesture in progress is drawn on the
  screen it began on, at one scale for the whole gesture: fitting where the
  window was and is instead shrank the picture as the window moved.
- A gesture's summary always states its options in full, defaults included.
- Key clashes are reported with the same sentence on every gesture involved,
  never relative to list position (`GestureWarning`, in Core; its sentences
  in `DisplayNames.swift`). In the list a
  gesture that needs attention carries a sign; the editor says what and has
  the button that settles it.
- The inspector is a row of permission icons, two columns of facts side
  by side (`Facts`: input and window; the gesture and its diagram), each
  value following the state by itself, and the log across the whole width,
  taking the height that is left. The log is the kit's `LogView`, the same
  as in Peka's Troubleshooting tab: its name, what is done with it (**Copy**,
  whose menu also copies the permission report and the settings; Clear)
  over lines that can be selected. Where the two differ, and why: here the
  header also has Detailed, Errors only and System log, and there is no
  log file, as the lines carry window titles and the user's commands;
  Peka's carry neither, are also a file, and its header opens it. Its rows are constant (dashes when empty) and values are
  truncated rather than allowed to widen the window.
- Windows are resizable and remember their frame; content never resizes
  a window.
- A row is identified by an id, never by its place in the list. Gestures and
  commands have no ids in preferences, so `GestureRow` (Core) makes them, in
  memory only, and `StableIdentity` (Core, tested) carries them from one version of
  the list to the next: an unchanged or edited item keeps its id, also when
  the list is rewritten by `defaults write`. View state (selected, flashing,
  awaiting deletion) is keyed by id, and bindings look the row up by id.
  With rows identified by index, deleting one handed its expansion and the
  text field being typed in to the next. A selected gesture that is gone
  hands the selection to the first; one deleted, to the next.
- What an option means depends on the gesture's operation, and
  `WindowGesture` keeps its own rules on every change (a native move has
  macOS's keys, no press setting, no bringing to front). Do not repeat those
  rules where a gesture is edited.
- Never write through a struct binding twice in one closure; the second write
  is based on the old value. Build the new value, then assign once.

## AeroSpace

The interoperability case the press options exist for. AeroSpace re-lays-out
a window on every moved or resized notification unless it believes the window
is being dragged: `NSEvent.pressedMouseButtons == 1` and the window natively
focused. It lets go of the window until a global `leftMouseUp`. Any change of
position counts as a move, so live re-tiling during a resize only works from
the bottom-right corner. While an app has a sheet
open, the sheet is its focused window, so AeroSpace puts the window back
after any drag, by its title bar too.
