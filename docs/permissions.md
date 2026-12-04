# How macOS answers about the permission

What Poltergeist can ask macOS about the permission, how current each answer
is, and what the app does with it. Measured on macOS 27.2.1 (December 2026),
from the app, small probes and HIServices' disassembly. Where 27.3 may
differ, `docs/macos-27.3.md` says so.

## Who answers, and how current it is

| Source | How current | Used for |
| --- | --- | --- |
| tccd, `TCCAccessCheckAuditToken` (private) | Asks tccd every time, about 5 ms; exact | Whether the permission is granted (`Permission.isGranted`): the windows, and whether other applications may be asked at all |
| tccd, `TCCAccessPreflight` (private) | About 5 ms, but keeps its first answer through the run | Whether Poltergeist is in the list in System Settings, switched on or off (`Permission.isListed`): what the permission button does |
| `com.apple.tcc.access.changed` (Darwin notification) | Posted by tccd 5–10 ms *after* it writes a change, any app's, any service's | When to read tccd again (`SystemStatus`) |
| `com.apple.accessibility.api` (distributed notification) | Posted by System Settings about 7 ms *before* tccd writes the change | Nothing: it comes too early |
| `AXIsProcessTrusted()` | A cache in the process, emptied by `com.apple.accessibility.api` and filled again by the next call; never emptied by `tccutil reset`. Asked while Poltergeist is not trusted, it adds Poltergeist to the list, switched off | Nothing, but a fallback if tccd's functions are gone |
| `CGPreflightPostEventAccess()`, `CGPreflightListenEventAccess()` | Fixed when the process starts | The report only, and a fallback |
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
- **`CGPreflight…Access()` answers as at launch.** After a grant made while
  Poltergeist ran, `CGPreflightPostEventAccess()` said no while the virtual
  press worked; after a revoke both said yes until a restart.
- **The permission covers posting events and Input Monitoring.** Poltergeist
  has no PostEvent or ListenEvent entry of its own, and tccd says no to
  those services, while posting works with the permission alone.
- **macOS shows its dialog only while Poltergeist is not in the list.** Once
  it is, switched on or off, asking (`AXIsProcessTrustedWithOptions` with the
  prompt option) shows nothing. `TCCAccessPreflight` answers 0 for an
  entry switched on, 1 for one switched off, 2 for none, but keeps its first
  answer through the run: started switched off and then granted, it still
  said 1; started granted, 0. So it is taken only for whether there is an
  entry (anything but 2), and having asked during the run counts as listed
  too. The report gives the number.

## What Poltergeist does

- The permission's status comes from tccd (`Permission.isGranted`), read
  again on every `com.apple.tcc.access.changed`, and every 2 s while a window
  is open in case that undocumented notification does not come.
- No other application is asked anything while tccd says the permission is
  missing (`Permission.lastKnownGranted`, checked in `AXWindow.find`). A
  gesture's begin asks tccd afresh; the inspector's probe goes by the last
  answer. Otherwise the call is made and its `AXError` decides.
- *Post events* and *Input monitoring* are allowed when tccd allows the
  permission or the service's own entry (`Permission.mayPostEvents`,
  `mayListenToInput`).
- The permission button asks only while Poltergeist is not in the list
  (`PermissionStep`, in Core); once it is, the button opens the pane, and
  the hint to drag the icon into the list is gone.
- **Copy ▸ Copy Settings** reports the answers above, the public checks
  labelled with how stale they can be, but not `AXIsProcessTrusted()`:
  asking it would put Poltergeist in the list.
