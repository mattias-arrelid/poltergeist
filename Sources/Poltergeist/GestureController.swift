import AppKit
import PoltergeistCore
import Synchronization

/// Watches modifier keys, the pointer and the press, and drives window gestures.
///
/// It decides nothing itself. It turns what it sees into observations for the
/// `GestureEngine`, and carries out the effects the engine answers with:
/// raising the click shield, posting the virtual press, telling the
/// `WindowDriver` to begin, follow and end.
///
/// Input is only observed, never intercepted: a passive monitor cannot stall
/// or swallow input the way an active event tap can. Gestures that involve a
/// press of their own use the click shield instead (see `ClickShield`).
@MainActor
final class GestureController {
  private let settings: AppSettings
  private let inspector: InspectorState
  private let activity: GestureActivity
  private let driver: WindowDriver
  private let shield = ClickShield()
  private var engine = GestureEngine()
  /// For keys and presses: always there, while watching.
  private var monitors: [Any] = []
  /// For the pointer's movement: there only while it can matter
  /// (`GestureEngine.needsPointer`), or the inspector shows it. A global
  /// monitor has every movement delivered to this process a second time.
  private var pointerMonitors: [Any] = []

  /// The keys as of the last event that told us. The shield's timer has no
  /// event of its own to read them from.
  private var lastHeld: ModifierSet = []
  private var lastTickPointer = CGPoint.zero
  /// Runs while the shield is up; see `tick()`.
  private var shieldTimer: Timer?
  /// How often `tick()` runs: as often as a display refreshes, so a window
  /// moved by the timer moves as smoothly as one moved by events.
  private static let tickInterval: TimeInterval = 1.0 / 60
  /// Whether to stop believing `lastHeld`; see `tick()`.
  private var standDown = StandDown()
  /// While a virtual press waits for the shield: which run, since when, and
  /// whether the wait has been logged. For the log only.
  private var pressWait: (run: Int, since: ContinuousClock.Instant, isLogged: Bool)?
  /// How long a virtual press waits before the log says what is in its way.
  /// A tick or two is usual: the shield has just been ordered front.
  private static let pressWaitWorthLogging: Duration = .milliseconds(100)
  /// The run whose virtual press was held back for want of the permission,
  /// so that it is logged once.
  private var pressHeldBack: Int?

  /// For the detailed log: what was last logged, so only changes are.
  private var lastLoggedEventType: NSEvent.EventType?
  private var lastLoggedState = ""

  /// What to do about an application Poltergeist may not control, and when
  /// (`ChosenAppsOffer`).
  private var offer = ChosenAppsOffer()
  /// Carries that out: asks macOS, and opens settings at the permission.
  private let offerToAllow: (ChosenAppsOffer.Step) -> Void

  init(
    settings: AppSettings, inspector: InspectorState, activity: GestureActivity,
    offerToAllow: @escaping (ChosenAppsOffer.Step) -> Void
  ) {
    self.offerToAllow = offerToAllow
    self.settings = settings
    self.inspector = inspector
    self.activity = activity
    // The driver is made before `self` exists; the relay reaches `self` once
    // it does.
    let relay = DriverRelay()
    driver = WindowDriver { [weak inspector] event in
      Task { @MainActor in
        if case .noWindow(let gesture, let run) = event {
          relay.controller?.foundNoWindow(for: gesture, run: run)
        }
        if case .notChosen(let bundleIdentifier) = event {
          relay.controller?.offer.refused(bundleIdentifier)
          relay.controller?.offerIfQuiet()
        }
        inspector?.receive(event)
      }
    }
    relay.controller = self
  }

  /// The driver found nothing to act on for `gesture`: the engine says what
  /// becomes of its virtual press.
  private func foundNoWindow(for gesture: WindowGesture, run: Int) {
    let effects = engine.foundNoWindow(run: run)
    guard !effects.isEmpty else { return }
    trace("\(gesture.label) has no window to act on, so no virtual press either")
    perform(effects, at: ScreenSpace.pointer, waitingForEnd: false)
  }

  /// Acts on an application a gesture was refused on once that gesture is
  /// over and the shield is down: macOS's prompt or a window opened under a
  /// pointer still dragging would take the drag, or sit under the shield.
  private func offerIfQuiet() {
    if let step = offer.take(isQuiet: engine.active == nil && !shield.isUp) {
      offerToAllow(step)
    }
  }

  func start() {
    guard monitors.isEmpty else { return }
    monitors = makeMonitors([.flagsChanged, .leftMouseDown, .leftMouseUp])
    // Keys already held: no event will tell of them.
    lastHeld = ModifierSet(CGEventSource.flagsState(.combinedSessionState))
    feed(.keysChanged, held: lastHeld)
  }

  /// Global monitors see events going to other applications; the local
  /// monitor covers our own windows, the click shield among them.
  private func makeMonitors(_ mask: NSEvent.EventTypeMask) -> [Any] {
    let global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
      MainActor.assumeIsolated { self?.handle(event) }
    }
    let local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
      MainActor.assumeIsolated { self?.handle(event) }
      return event
    }
    return [global, local].compactMap(\.self)
  }

  /// Listens for the pointer's movement, or stops, as needed now.
  private func updatePointerMonitors() {
    let isWanted = !monitors.isEmpty && (engine.needsPointer || inspector.isVisible)
    guard isWanted == pointerMonitors.isEmpty else { return }
    if isWanted {
      pointerMonitors = makeMonitors([.mouseMoved, .leftMouseDragged])
    } else {
      for monitor in pointerMonitors { NSEvent.removeMonitor(monitor) }
      pointerMonitors = []
    }
  }

  /// Stops watching the pointer while one of the app's own menus is open, and
  /// starts again afterwards.
  ///
  /// A global mouse-moved monitor has every pointer movement delivered to
  /// this process a second time. The menu's tracking loop draws from the same
  /// event queue, and with the monitor installed its hover highlight skipped
  /// movements. No gesture can be meant while the app's menu is open anyway.
  func setSuspended(_ suspended: Bool) {
    if suspended {
      trace("menu open: pointer monitoring paused")
      // Not waiting for the end commands: the menu would hang until they are done.
      stop(waitingForEnd: false)
    } else {
      trace("menu closed: pointer monitoring resumed")
      start()
    }
  }

  /// Ends a gesture in progress and stops watching. Nothing is left held or
  /// up, and the end signal and commands follow every begin.
  ///
  /// - Parameter waitingForEnd: returns only once the end signal and commands
  ///   are done. For quitting, where the process would be gone before them.
  func stop(waitingForEnd: Bool) {
    for monitor in monitors { NSEvent.removeMonitor(monitor) }
    monitors = []
    lastHeld = []
    perform(engine.stop(), at: ScreenSpace.pointer, waitingForEnd: waitingForEnd)
    updatePointerMonitors()
  }

  /// Called when the inspector window opens or closes.
  func setInspecting(_ inspecting: Bool) {
    driver.isInspecting.store(inspecting, ordering: .relaxed)
    updatePointerMonitors()
  }

  // MARK: - Observing

  private func handle(_ event: NSEvent) {
    if VirtualPress.isOurs(event) {
      traceDetail("event: our own virtual \(Self.name(of: event.type))")
      // Its keys are not the user's (it carries none), so `lastHeld` stays.
      if event.type == .leftMouseDown { feed(.virtualPress, held: lastHeld) }
      return
    }
    // Movement comes in runs of one type; log where a run starts.
    if event.type != lastLoggedEventType {
      lastLoggedEventType = event.type
      traceDetail("event: \(Self.name(of: event.type))")
    }
    let input: GestureEngine.Input? =
      switch event.type {
      case .mouseMoved: .pointerMoved
      case .leftMouseDragged: .pointerDragged
      case .leftMouseDown: .press
      case .leftMouseUp: .release
      case .flagsChanged: .keysChanged
      default: nil
      }
    guard let input else { return }
    lastHeld = ModifierSet(event.modifierFlags)
    feed(input, held: lastHeld)
  }

  /// While the shield is up, the pointer is over one of our own windows, and
  /// which mouse events an inactive app's window is sent is not something to
  /// build on. So the engine is also fed by a timer, from the system's state
  /// instead of from events. Feeding it both ways is harmless — an unchanged
  /// position or state is a no-op.
  private func tick() {
    let pointer = ScreenSpace.pointer
    let moved = pointer != lastTickPointer
    lastTickPointer = pointer

    // Safety net against a shield that outstays its welcome, which would
    // make the whole screen unclickable: if the system is sure no modifier
    // key is down, believe it. (Both sources, so that one of them missing a
    // key cannot lower the shield mid-gesture. Read from a timer like this,
    // `NSEvent.modifierFlags` is as fresh as the system's own state; it is
    // only during a click on the menu bar icon that it lagged.)
    let live = ModifierSet(CGEventSource.flagsState(.combinedSessionState))
      .union(ModifierSet(NSEvent.modifierFlags))
    if standDown.shouldStandDown(believed: lastHeld, reported: live, at: .now) {
      trace("no modifier keys are held any more; standing down")
      lastHeld = []
    }

    feed(.tick(pointerMoved: moved), held: lastHeld)
  }

  private func feed(_ input: GestureEngine.Input, held: ModifierSet) {
    let pointer = ScreenSpace.pointer
    let systemPress = VirtualPress.systemReportsPress
    let effects = engine.handle(
      input, held: held, systemReportsPress: systemPress,
      gestures: WindowGesture.runnable(
        settings.gestures,
        virtualPressArrives: Permission.lastKnownGrant.load(ordering: .relaxed).virtualPressArrives),
      enabled: settings.enabled)
    log(held: held, systemPress: systemPress, effects: effects)
    perform(effects, at: pointer, waitingForEnd: false)
    updatePointerMonitors()
    offerIfQuiet()

    // Not while one of our own menus is open: its tracking loop shares the
    // main thread, and nothing in the inspector is worth making it stutter.
    if inspector.isVisible, RunLoop.current.currentMode != .eventTracking {
      inspector.observe(
        held: held, pointer: pointer, press: pressDescription(), candidate: engine.selected,
        active: engine.active, probe: { [driver] in driver.probe($0, at: pointer, asking: $1) })
    }
  }

  // MARK: - Carrying out

  private func perform(_ effects: [GestureEngine.Effect], at pointer: CGPoint, waitingForEnd: Bool)
  {
    for effect in effects {
      switch effect {
      case .raiseShield:
        raiseShield()
      case .lowerShield:
        lowerShield()
      case .tryVirtualPress:
        // Not while tccd says the permission is missing: posting an event
        // then makes macOS put up its "would like to control this Mac"
        // dialog and add Poltergeist to the list, switched off (macOS
        // 27.2.1). The press waits; the window lookup is refused as well,
        // and the engine drops the press (`foundNoWindow`).
        guard Permission.lastKnownGrant.load(ordering: .relaxed).mayAsk else {
          if pressHeldBack != engine.run {
            pressHeldBack = engine.run
            trace("virtual press not posted: Poltergeist does not have the permission")
          }
          continue
        }
        // Only once the system confirms the shield is what lies under the
        // pointer, so the press cannot click anything else.
        guard shield.isFrontmost(at: pointer) else {
          noteVirtualPressWaits(at: pointer)
          continue
        }
        pressWait = nil
        VirtualPress.post(.leftMouseDown, at: pointer)
        engine.virtualPressPosted()
        // Posted either way: macOS's answer to the question is not known to
        // be the last word on whether the press arrives (docs/permissions.md).
        if Permission.mayPostEvents {
          trace("virtual press started")
        } else {
          traceError(
            "virtual press posted, but macOS says Poltergeist may not post events, so it may not "
              + "arrive. Allow Poltergeist in System Settings → \(PermissionPane.path).")
        }
      case .endVirtualPress(let ending):
        endVirtualPress(ending, at: pointer)
      case .begin(let gesture, let onSameWindow):
        // Our own windows are found here, on the main thread, and driven —
        // or, in a macOS built-in move, merely watched — through AppKit.
        let under = WindowServer.underPointer(at: pointer)
        driver.begin(
          gesture, run: engine.run, at: pointer, under: under, own: OwnWindow.of(under),
          onSameWindow: onSameWindow)
      case .update:
        driver.update(to: pointer)
      case .end:
        if waitingForEnd {
          driver.endAndWait()
        } else {
          driver.end()
        }
      case .flightOver:
        if waitingForEnd {
          driver.endFlightAndWait()
        } else {
          driver.endFlight()
        }
      }
    }
    // Only when it changes: the windows observe it.
    let isRunning = engine.active != nil
    if activity.isRunning != isRunning { activity.isRunning = isRunning }
  }

  /// Logs, once per gesture, a virtual press that has waited for the shield
  /// longer than usual, with whose window is in the way. Otherwise a press
  /// that never comes would leave no trace.
  private func noteVirtualPressWaits(at pointer: CGPoint) {
    let now = ContinuousClock.now
    guard let wait = pressWait, wait.run == engine.run else {
      pressWait = (engine.run, now, false)
      return
    }
    guard !wait.isLogged, now - wait.since >= Self.pressWaitWorthLogging else { return }
    pressWait?.isLogged = true
    let inFront = shield.applicationInFront(at: pointer)
    trace(
      "virtual press waiting: "
        + (inFront.map { "a window of \($0) is above the click shield" }
          ?? "the click shield is not under the pointer yet"))
  }

  private func endVirtualPress(_ ending: PressState.Ending, at pointer: CGPoint) {
    switch ending {
    case .nothing:
      break
    case .neverStarted:
      trace("virtual press never started")
    case .handedOver:
      trace("virtual press ended: the user's own press takes over")
    case .release:
      // Released whether or not the shield is still on top: a button left
      // down is worse than a stray release, which apps ignore.
      VirtualPress.post(.leftMouseUp, at: pointer)
      trace("virtual press ended")
    }
  }

  private func raiseShield() {
    shield.raise()
    guard shieldTimer == nil else { return }
    lastTickPointer = ScreenSpace.pointer
    let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    RunLoop.main.add(timer, forMode: .common)
    shieldTimer = timer
  }

  private func lowerShield() {
    shieldTimer?.invalidate()
    shieldTimer = nil
    standDown.reset()
    shield.lower()
  }

  // MARK: - Logging and the inspector

  /// Detailed log: what the engine was working from, whenever that changes,
  /// and what it decided whenever that is more than "carry on".
  private func log(held: ModifierSet, systemPress: Bool, effects: [GestureEngine.Effect]) {
    guard Trace.isDetailed.load(ordering: .relaxed) else { return }
    let state =
      "keys=\(held.isEmpty ? "none" : held.names.joined(separator: "+")) "
      + "system press=\(systemPress) real press=\(engine.press.isReal) "
      + "virtual press=\(engine.press.virtual)"
    if state != lastLoggedState {
      lastLoggedState = state
      traceDetail("state: \(state)")
    }
    let decisions = effects.compactMap { effect -> String? in
      switch effect {
      case .begin(let gesture, let onSameWindow):
        "begin \(gesture.label)" + (onSameWindow ? " on the same window" : "")
      case .end: "end"
      case .flightOver: "flight over"
      case .raiseShield, .lowerShield, .tryVirtualPress, .endVirtualPress, .update: nil
      }
    }
    if !decisions.isEmpty {
      traceDetail("decision: \(decisions.joined(separator: ", then "))")
    }
  }

  private static func name(of type: NSEvent.EventType) -> String {
    switch type {
    case .mouseMoved: "pointer moved"
    case .leftMouseDragged: "pointer dragged"
    case .leftMouseDown: "press"
    case .leftMouseUp: "release"
    case .flagsChanged: "keys changed"
    default: "type \(type.rawValue)"
    }
  }

  private func pressDescription() -> String {
    let system = VirtualPress.systemReportsPress ? "yes" : "none"
    let state =
      switch engine.press.virtual {
      case .none: system
      case .pending: "\(system) — virtual press waiting for the click shield"
      case .down: "\(system) — virtual, held by Poltergeist"
      }
    return shield.isUp ? "\(state) · click shield up" : state
  }
}

extension ModifierSet {
  init(_ flags: CGEventFlags) {
    var set: ModifierSet = []
    if flags.contains(.maskSecondaryFn) { set.insert(.fn) }
    if flags.contains(.maskControl) { set.insert(.control) }
    if flags.contains(.maskAlternate) { set.insert(.option) }
    if flags.contains(.maskCommand) { set.insert(.command) }
    if flags.contains(.maskShift) { set.insert(.shift) }
    self = set
  }

  init(_ flags: NSEvent.ModifierFlags) {
    var set: ModifierSet = []
    if flags.contains(.function) { set.insert(.fn) }
    if flags.contains(.control) { set.insert(.control) }
    if flags.contains(.option) { set.insert(.option) }
    if flags.contains(.command) { set.insert(.command) }
    if flags.contains(.shift) { set.insert(.shift) }
    self = set
  }
}

/// Carries the driver's events to the controller, which does not exist yet
/// when the driver is made.
@MainActor
private final class DriverRelay {
  weak var controller: GestureController?
}
