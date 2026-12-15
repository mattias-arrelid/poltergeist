# How macOS answers about the permission

What Poltergeist can ask macOS about the permission, how current each answer
is, and what the app does with it. Measured in December 2026 on macOS 27.2.1,
from the app, small probes and HIServices' disassembly, and on 27.3 (26C62),
from the app. What 27.3 changed has a section of its own below.

## Who answers, and how current it is

| Source | How current | Used for |
| --- | --- | --- |
| tccd, `TCCAccessCheckAuditToken` (private) | Asks tccd every time, about 5 ms; exact | Whether the permission is granted (`Permission.isGranted`): the windows, and whether other applications may be asked at all |
| tccd, `TCCAccessPreflightWithAuditToken` (private) | Every time; follows an entry added or removed at once | Whether Poltergeist is in the list in System Settings, switched on or off (`Permission.isListed`): what the permission button does |
| `AXIsProcessTrustedWithOptions` with `kAXTrustedCheckOptionTargetBundleIdentifier` (public, macOS 27.3) | Current: an app chosen in System Settings while Poltergeist ran was allowed at the next ask (26C62) | Under a grant for chosen apps, whether an application may be asked (`Permission.mayControl`); asked only while Poltergeist is in the list |
| tccd, `TCCAccessPreflight` (private) | Keeps its first answer through the run | Nothing |
| `com.apple.tcc.access.changed` (Darwin notification) | Posted by tccd 5–10 ms *after* it writes a change, any app's, any service's | When to read tccd again (`SystemStatus`) |
| `com.apple.accessibility.api` (distributed notification) | Posted by System Settings about 7 ms *before* tccd writes the change | Nothing: it comes too early |
| `AXIsProcessTrusted()` | A cache in the process, emptied by `com.apple.accessibility.api` and filled again by the next call; never emptied by `tccutil reset`. Asked while Poltergeist is not trusted, it adds Poltergeist to the list, switched off | Nothing, but a fallback if tccd's functions are gone |
| `CGPreflightPostEventAccess()`, `CGPreflightListenEventAccess()` | A cache in the process, refreshed at moments of its own | The report only, and a fallback |
| The application whose window is asked about | Keeps a refusal: see below | The answer to every Accessibility call |

## What we learned the hard way

- **An application asked while the permission is missing goes on refusing.**
  Started without the permission, Poltergeist could try a gesture (refused,
  `apiDisabled`), then be granted it: every further gesture on that window
  was refused until Poltergeist restarted, while tccd and
  `AXIsProcessTrusted()` both said yes. Granted *before* any gesture, the
  same gestures worked. Each application that answers Accessibility calls
  keeps, per caller, whether the caller may make them (HIServices'
  `_gPortAccessStatusCache`, cleared when the caller's process ends or on
  `com.apple.accessibility.api`). Posting that notification again after
  tccd's write arrived in time and did not clear the refusal (#41, closed),
  so the refusal is kept somewhere else as well, or not cleared by it.
  Rectangle and AeroSpace never meet this: they ask no application anything
  until they are trusted.
- **After a revoke, some applications went on answering**, and windows still
  moved, jerkily, until Poltergeist stopped asking them.
- **`AXIsProcessTrusted()` can be stale in both directions.** System Settings'
  notification empties its cache before tccd has the change; a call in
  between fills it with the old answer, which then stays until the next
  notification (Soufflé, `damione1/souffle#350`; AltTab's
  `SystemPermissions.swift`). `tccutil reset` posts no notification, so it
  said yes for a whole run in which every call was refused.
- **`AXIsProcessTrusted()` is not a plain question.** Asked while
  Poltergeist is not trusted, HIServices registers the attempt
  (`__AXRegisterControlComputerAccess`), and Poltergeist appears in the list,
  switched off: removed from the list, it came back as soon as Copy Settings
  asked. So do Accessibility calls refused for want of the permission. Only
  tccd's functions and `CGPreflight…` ask without adding anything.
- **Posting an event asks for the permission.** Without it, the virtual
  press (`CGEvent.post`) made macOS put up its "would like to control this
  Mac" dialog in mid-gesture, and add Poltergeist to the list. It is not
  posted while tccd says the permission is missing.
- **`CGPreflight…Access()` is a cache in the process.** After a grant made
  while Poltergeist ran, `CGPreflightPostEventAccess()` said no while the
  virtual press worked, in one run until the end and in another only for a
  while; after a revoke both said yes until a restart.
- **The permission covers posting events and Input Monitoring.** Poltergeist
  has no PostEvent or ListenEvent entry of its own, and tccd says no to
  those services, while posting works with the permission alone.
- **macOS shows its dialog only while Poltergeist is not in the list.** Once
  it is, switched on or off, asking (`AXIsProcessTrustedWithOptions` with the
  prompt option) shows nothing. `TCCAccessPreflight` answers 0 for an
  entry switched on, 1 for one switched off, 2 for none, but keeps its first
  answer through the run: removed from the list while running, Poltergeist
  still counted as listed, so the button opened a pane without it. `TCCAccessPreflightWithAuditToken`, given
  Poltergeist's own audit token, answers the same numbers and follows an
  entry added or removed at once (measured with a probe app and `tccutil
  reset`). Only whether there is an entry is taken from it (anything but
  2). The report gives the number.

## macOS 27.3: all apps, or chosen ones

27.3 moved apps that control other apps to a new pane, **System & App
Protection Override**. The user grants the permission for everything
(**Override System Protections**) or for **Choose Apps**, each app set to
**Ask First** (the default) or **Always**. Measured on 26C62, unless another
source is named.

**Getting into the list**

- A grant made before 27.3 stays, as the whole override, and everything
  works as before: no prompt, and tccd says yes as it did.
- Asking (`AXIsProcessTrustedWithOptions` with the prompt option) shows no
  dialog, but puts Poltergeist under **+ ▸ Recently Requested**. So the
  permission button asks *and* opens the pane.
- The list has no switches, and takes no dragged app: the icon bounces back.

**Telling the grants apart**

| | No entry | Choose Apps | Whole override |
| --- | --- | --- | --- |
| `TCCAccessCheckAuditToken`, `kTCCServiceAccessibility` | no | **no** | yes |
| `TCCAccessPreflightWithAuditToken`, the same service | 2 | **1** | 0 |
| `AXIsProcessTrustedWithOptions`, target all applications | not asked | no | yes |
| The same, target one application | not asked | yes for *Always*; no for *Ask First* until approved, and for an app not chosen | yes |

- Going by tccd's yes or no alone, nothing works under Choose Apps. On 27.3,
  listed and refused is a grant for chosen apps (`PermissionGrant`); before
  27.3 it is an entry switched off.
- The target options, `kAXTrustedCheckOptionTargetBundleIdentifier` and
  `kAXTrustedCheckTargetAllApplications`, are public and new in 27.3.
  Poltergeist looks them up at run time, so it builds with older SDKs. Before
  27.3 the permission's own answer stands in (`Permission.mayControl`).
- **An *Ask First* app cannot be told from one not chosen** before the user
  answers. The target check says no to both, and tccd answers alike for
  every app, also with the app's audit token as `kTCCIndirectObjectAuditToken`.
- The target check with the prompt option answers false at once. For an *Ask
  First* app it brings up macOS's "Allow … to temporarily control …?"; after
  **Allow Until Tomorrow** gestures work, with no restart. For an app not
  chosen it shows nothing.

**What does not work under Choose Apps**

- Posted events whose target is Poltergeist itself. The virtual press lands
  on our own click shield, and System Settings does not offer Poltergeist as
  one of its own chosen apps, so macOS drops the press.
- `CGEvent.postToPid` is no way round: it changes neither
  `NSEvent.pressedMouseButtons`, which is all AeroSpace goes by, nor
  `CGEventSource.buttonState`. Without the press AeroSpace puts a tiled
  window back once the pointer stops.
- The Accessibility hit-test: the system-wide element fails with
  `cannotComplete` (TypeWhisper). An application's own element answers.
- `NSEvent` global monitors do work, keys included, with Input Monitoring off.

**The menu bar** lists every app Poltergeist controlled, and when. Each
application *asked* counts, not only each window moved: the inspector, asking
about whatever was under the pointer, listed everything the pointer passed.

**Not measured:** whether `com.apple.tcc.access.changed` comes for a change
to the chosen apps (the 2 s poll covers an open window, and every gesture
asks afresh); whether Choose Apps can become the whole override without
removing Poltergeist from the list first; whether `tccutil reset
Accessibility` also clears an entry of PostEvent's own.

## What Poltergeist does

- The permission's status comes from tccd (`Permission.isGranted`), read
  again on every `com.apple.tcc.access.changed`, and every 2 s while a window
  is open in case that undocumented notification does not come.
- No other application is asked anything while tccd says the permission is
  missing (`Permission.lastKnownGrant`, checked in `AXWindow.find`). A
  gesture's begin asks tccd afresh; the inspector's probe goes by the last
  answer. Such a gesture is logged as "… was not asked because Poltergeist
  does not have the permission", with no `AXError`, since none was asked.
  Otherwise the call is made, its `AXError` decides, and the log names it
  (`AXError.cannotComplete, -25204`).
- Under a grant for chosen apps:
  - each application is checked first (`Permission.mayControl`), and one that
    may not be controlled is not asked ("… is not one of the apps Poltergeist
    may control"); the hit-test is skipped;
  - once such a gesture is over, macOS is asked with the prompt option, which
    is what brings up its prompt for an *Ask First* app. At the second refusal
    on the same app, once per launch, settings opens too (`ChosenAppsOffer`);
  - a gesture with a virtual press runs without it (`WindowGesture.runnable`),
    and its row in settings says what that costs;
  - settings and the inspector show it as a state of its own, in orange.
- The inspector reads the window list and asks no application, unless its
  **Ask its app** switch is on.
- *Virtual press* (posting events) is allowed when tccd allows the
  permission or the service's own entry (`Permission.mayPostEvents`).
  Input Monitoring is not needed, and only reported: the key monitors work
  without it (also under a grant for chosen apps, 27.3).
- The permission button asks only while Poltergeist is not in the list
  (`PermissionStep`, in Core); once it is, the button opens the pane.
  Removed from the list,
  Poltergeist asks again. Having asked during the run counts as listed only
  where tccd cannot be asked.
- **Copy ▸ Copy Settings** reports the answers above, the public checks
  labelled with how stale they can be, but not `AXIsProcessTrusted()`:
  asking it would put Poltergeist in the list.

## Sources for 27.3

- Apple: [Developer News, Nov 16 2026](https://developer.apple.com/news/?id=oqng0zjk),
  [Support 149699](https://support.apple.com/en-us/149699),
  [27.3 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes),
  and `AXUIElement.h` in the 27.3 SDK for the target options.
- Developer Forums: [857997](https://developer.apple.com/forums/thread/857997)
  (event taps, PostEvent, the pane's address),
  [858535](https://developer.apple.com/forums/thread/858535) (PostEvent and
  MDM), [862773](https://developer.apple.com/forums/thread/862773) (the prompt
  with another app as target), [863041](https://developer.apple.com/forums/thread/863041)
  (event taps get no events under Choose Apps).
- [TypeWhisper/typewhisper-mac#2054](https://github.com/TypeWhisper/typewhisper-mac/issues/2054):
  Choose Apps and *Ask First*, measured with a probe on beta 2.
- AeroSpace (PR #2461) uses the target check too, and requires all apps.
