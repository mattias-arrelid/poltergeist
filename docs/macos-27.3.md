# macOS 27.3 and the permission

Working notes, written in December 2026 against macOS 27.3 betas 2 and 3,
for the paths in Poltergeist that 27.3 may change. Delete this file once 27.3
has shipped, every row below is settled, and what is still true has moved into
`AGENTS.md` and `docs/reference.md`.

## What changes

macOS 27.0 renamed Privacy & Security → Accessibility to **Device Control
and Data Access**. 27.3 (from beta 2) splits that list in two:

- **Accessibility**, for assistive tools only (screen readers, voice
  control). It has no + button.
- **System & App Protection Override**, for apps that control other apps:
  Poltergeist. The user grants it either for **specific apps** ("Choose
  Apps", each one *Ask First* or *At Any Time*), or for everything ("Bypass
  System Protections", behind a chain of warnings).

Apple says that:

- grants made before 27.3 stay in effect;
- "known apps" keep the old experience (not defined; a self-signed app is
  unlikely to be one);
- entitlements that keep the old experience exist only for backup apps and
  assistive tools, and their details are "available soon";
- a transparency indicator shows while an app controls another one through
  the override.

Developers report, on 27.3 beta 2:

- `AXIsProcessTrustedWithOptions` with the prompt option shows nothing, and
  tccd logs "kTCCServiceAccessibility does not allow prompting". Switcher3way
  reports no dialog on 27.0 either.
- `x-apple.systempreferences:…?Privacy_Accessibility` opens the Override pane
  (Cap), or does nothing (a forum report). DTS: that URL "has never been
  documented".
- Posting events is its own TCC service, PostEvent. It was always listed with
  Accessibility, and on 27.3 it is listed under the Override. There is a
  PostEvent bug in beta 2 (FB25626409; DTS knows the cause, and the fix is in
  no seed yet).
- Listen-only event taps need Input Monitoring. Nobody has reported on
  `NSEvent` global monitors.
- Under Choose Apps, Cap resized a chosen app's window with no further
  prompt. With *Ask First*, macOS asks "Allow … to temporarily control …?".
- DTS on 27.3 beta 3: it "changes a number of things in this space".

## The paths, one by one

| Path | Today | What 27.3 may do | Status |
| --- | --- | --- | --- |
| Asking for the permission: settings button, `AXIsProcessTrustedWithOptions` | Asks once, then opens the pane | The ask shows nothing: the first click does nothing visible | #10: on 27.3 the first click asks *and* opens the pane |
| Deep link `Privacy_Accessibility` | Opens Device Control and Data Access | Opens the Override pane, or nothing | Unverified; one constant (`PermissionPane.settingsURL`, #10) |
| The words: settings, inspector, README, reference, CONTRIBUTING | Said "Accessibility" | Pane renamed again | #9: names the pane by version (`PermissionPane`) |
| tccd's answer gating lookups (`Permission.lastKnownGranted`, in `AXWindow.find`) | No application is asked while tccd says no: one asked then goes on refusing after the grant, until Poltergeist restarts (27.2.1) | tccd says no under a per-app grant? Then nothing works although some apps are allowed | Test under Choose Apps. If tccd says no there, gate only where the grant is all or nothing; elsewhere the call's `AXError` decides, as before |
| Move and resize results, and the window lookup (`WindowDriver`) | Ignored | Refused for apps not chosen | #8, #17: each refused gesture is an error in the inspector (once per gesture), naming where to allow Poltergeist; the menu bar icon shows the warning sign |
| Opening settings at launch when not granted (`AppDelegate`) | Shows the settings window | Under a per-app grant, at every launch? | Open: depends on what tccd answers for `kTCCServiceAccessibility` under a per-app grant |
| Permission status (`Permission.isGranted`): tccd's `TCCAccessCheckAuditToken` for `kTCCServiceAccessibility`, re-read on `com.apple.tcc.access.changed`, and every 2 s while a window is open; `AXIsProcessTrusted()` if the function is gone | Exact, within a moment of every change (#16) | Override grants may be another service, or answered per app; the undocumented notification may not come for the new pane | Test: what tccd answers under Choose Apps and under Bypass, and whether the window and the menu bar icon follow a change with the settings window closed (only the notification updates them then) |
| What the app shows from that status: the settings window's permission row, the inspector's *Permission* row, the menu bar warning sign and *Permission Needed* item (#17) | Follow `isGranted` | If tccd says no under Choose Apps: a warning that never goes away, and an inspector saying gestures are ignored while some work | Open: a third state, "allowed for chosen apps", once tccd's answer is known |
| Virtual press: `CGEvent.post` (`VirtualPress`) | Posted, assumed to arrive | PostEvent refused or buggy; the press never arrives, so AeroSpace never sees a drag | #10, #22: the inspector shows *Post events*; a press macOS says may not be posted is an error |
| *Ask First* prompt while the click shield is up | — | A system prompt in mid-gesture, maybe under the shield, which takes every press until the keys come up (1 s fallback) | Test first. If it is under the shield: lower the shield when the window refuses |
| Global monitors: `flagsChanged`, `mouseMoved` (`GestureController.start`) | Work with Accessibility | Key events (`flagsChanged`) may need Input Monitoring; pointer events are not expected to | Test. The inspector's *Input monitoring* row shows `CGPreflightListenEventAccess()` (#22). While the shield is up, `tick()` reads the keys from `CGEventSource` too |
| `AXEnhancedUserInterface` on the target app (`EnhancedUserInterface`) | Set through AX on the app element | Refused for apps not chosen | Harmless: it is restored only if it was set |
| Bringing to front: `focus()`, AXRaise / AXFrontmost | Through AX | Refused for apps not chosen; `activate()` still works. Probably the first write, so where an *Ask First* prompt shows | #22: `focus()`'s first `AXError` is added to its log line, plainly: a refusal that matters also refuses the move, which is the error |
| Menu bar indicator | — | Shows on every gesture on another app's window | Say so in `docs/reference.md` once seen |
| Dragging the app's icon into the list (settings window, #13) | Adds Poltergeist to Device Control and Data Access, as + does | Does the Override list take a dropped app? | Test |
| Stable signature (`dev.py`, CONTRIBUTING) | One grant survives rebuilds | Each new grant now costs several confirmations | Unchanged; matters more |
| `tccutil reset Accessibility` (uninstall, `dev.py install` hint) | Resets the grant | Also needs `tccutil reset PostEvent`? | `docs/reference.md` lists both; test whether the second is needed |

## On a 27.3 machine or VM

Install a fresh build (`dev.py install`), with no earlier grant
(`tccutil reset Accessibility com.arrelid.poltergeist`). Open the inspector
with **Detailed** on, and check each of these. After each step, **Copy
Settings** gives what tccd and the public checks answer (`Permission.report`),
and the detailed log has the same each time a permission changes:

1. **Request Access…**: is Poltergeist added to System & App Protection
   Override? Does any dialog show? Which pane does the deep link open, with
   System Settings closed and with it already open?
2. Grant **Choose Apps** with one app (TextEdit), *At Any Time*:
   - What do the inspector's *Permission* and *Post events* rows say?
   - Does a move work on TextEdit? On Safari (not chosen), what does the log
     say?
3. The same with *Ask First*: does the prompt appear, where, and does it
   come up above the click shield (a press-and-hold gesture, and a virtual
   press)?
4. A virtual-press gesture: does AeroSpace see a drag? Does *Post events*
   say allowed?
5. Do the fn/control/option keys still reach the global monitor, both with
   no Input Monitoring and with it?
6. Grant **Bypass System Protections** and repeat 2 and 4.
7. Upgrade a 27.2 machine that already has the grant: does everything keep
   working with no new prompt?
8. Is the transparency indicator in the menu bar on every gesture?
9. After `tccutil reset Accessibility`, is the PostEvent grant gone too?
   The inspector counts posting events and Input Monitoring as allowed
   whenever the permission is granted, as on 27.2 (`Permission.swift`).
   Restart Poltergeist and compare its *Post events* and *Input monitoring*
   icons with the `CGPreflight…` lines that **Copy ▸ Copy Settings** shows:
   those are cached in the process, but current right after a launch. Where they disagree, the permission no
   longer covers the service.

Write down what you find against each path in the table, and act on it.

## Sources

- Apple: [Developer News, Nov 16 2026](https://developer.apple.com/news/?id=oqng0zjk),
  [Support 149699](https://support.apple.com/en-us/149699),
  [27.3 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes)
- Apple Developer Forums: [857997](https://developer.apple.com/forums/thread/857997)
  (event taps, PostEvent, deep link; DTS),
  [858535](https://developer.apple.com/forums/thread/858535) (PostEvent and
  MDM, beta 2 bug)
- Other developers: [CapSoftware/Cap#4424](https://github.com/CapSoftware/Cap/pull/4424)
  (API behaviour, measured),
  [OpenAdaptAI/OpenAdapt#2349](https://github.com/OpenAdaptAI/OpenAdapt/pull/2349),
  [WhisKeySwitch/Switcher3way#108](https://github.com/WhisKeySwitch/Switcher3way/pull/108),
  [rxhanson/Rectangle#1974](https://github.com/rxhanson/Rectangle/issues/1974),
  [Raycast changelog](https://www.raycast.com/changelog) (2.14)
- [Wojciech Kulik: the new warning](https://wojciechkulik.pl/blog/macos-27-3-new-accessibility-permission-warning-is-beyond-ridiculous/)
