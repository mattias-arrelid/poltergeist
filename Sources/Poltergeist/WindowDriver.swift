import AppKit
import CoreGraphics
import PoltergeistCore
import Synchronization

/// What the inspector shows about a gesture in progress.
struct SessionSnapshot: Equatable, Sendable {
  var gesture: WindowGesture
  var window: WindowInfo
  /// Resize only.
  var corner: Corner?
  var startFrame: CGRect
  var startPointer: CGPoint
  var pointer: CGPoint
  /// The frame we asked for.
  var targetFrame: CGRect
  /// The frame the application actually took, when it was read back.
  var actualFrame: CGRect?
  /// The bounds of the display the window began on, in the same
  /// coordinates as the frames; nil where none could be found.
  var screen: CGRect? = nil
}

/// Performs gestures on real windows.
///
/// Accessibility calls block on the target application, so they all happen on
/// a private serial queue. Pointer positions arrive faster than a slow
/// application can resize; only the latest one is kept ("latest wins"), so the
/// window never lags behind a backlog of stale positions.
final class WindowDriver: Sendable {
  enum Event: Sendable {
    /// A gesture began, progressed (inspecting only) or ended (`nil`).
    case session(SessionSnapshot?)
    /// Answer to `probe(at:)`.
    case probed(WindowInfo?)
    /// A gesture that began found nothing it could act on: the `run` it was
    /// begun with (`GestureEngine.run`).
    case noWindow(WindowGesture, run: Int)
    /// Under a grant for chosen apps: a gesture found a window of an
    /// application Poltergeist may not control, by its bundle identifier.
    /// Comes before the gesture's `.noWindow`.
    case notChosen(bundleIdentifier: String)
  }

  // AXUIElement is not Sendable; sessions never leave `queue`.
  private struct Session: @unchecked Sendable {
    /// Which `begin` made it (`Pending.generation`).
    let generation: Int
    let window: any TargetWindow
    let info: WindowInfo
    let gesture: WindowGesture
    let startFrame: CGRect
    let startPointer: CGPoint
    /// The display the window began on, looked up once, at the begin.
    let screen: CGRect?
    /// What each update asks of the window; nil for a native move, which
    /// only watches.
    let plan: FramePlan?
    var lastApplied: CGRect
    /// Whether a refused move or resize has been logged: once per gesture,
    /// not at pointer rate.
    var hasReportedFailure = false
    /// Until when the application is left alone, after it did not answer.
    var quietUntil: DispatchTime?
    /// When the inspector was last told how the gesture is going.
    var lastReport: DispatchTime?
    /// The pointer of an update the inspector has not been told about yet,
    /// and whether a report of it is scheduled.
    var unreportedPointer: CGPoint?
    var isReportScheduled = false
    var isQuiet: Bool { quietUntil.map { $0 > .now() } ?? false }

    func snapshot(pointer: CGPoint, actual: CGRect?) -> SessionSnapshot {
      SessionSnapshot(
        gesture: gesture, window: info,
        corner: gesture.operation == .resize ? plan?.corner : nil,
        startFrame: startFrame, startPointer: startPointer, pointer: pointer,
        targetFrame: lastApplied, actualFrame: actual, screen: screen)
    }

    /// The bounds of the display under a point, in global display
    /// coordinates (top left origin, y down), as Accessibility's frames are.
    static func display(containing point: CGPoint) -> CGRect? {
      var display = CGDirectDisplayID()
      var count: UInt32 = 0
      guard CGGetDisplaysWithPoint(point, 1, &display, &count) == .success, count > 0 else {
        return nil
      }
      return CGDisplayBounds(display)
    }
  }

  // AXUIElement is not Sendable; this never leaves `queue`.
  private struct Flight: @unchecked Sendable {
    let window: any TargetWindow
    let info: WindowInfo
  }

  /// The latest pointer, and which gesture it is for.
  ///
  /// `generation` counts `begin` and `end` calls, as they are made. A pointer
  /// is applied only to the session of its own generation: an update already
  /// scheduled when the keys changed runs on the queue before the old
  /// session's end, and would otherwise move its window by the new gesture's
  /// pointer.
  private struct Pending {
    var pointer: CGPoint?
    var generation = 0
    var isScheduled = false

    /// A gesture begins or ends: no pointer so far belongs to what comes next,
    /// and an update scheduled for the last one — perhaps waiting out an
    /// application that did not answer — does not hold up the next one's.
    mutating func nextGeneration() -> Int {
      pointer = nil
      isScheduled = false
      generation += 1
      return generation
    }
  }

  private let queue = DispatchQueue(
    label: "com.arrelid.poltergeist.accessibility", qos: .userInteractive)
  /// For the inspector's probes; see `probe(at:)`.
  private let probeQueue = DispatchQueue(
    label: "com.arrelid.poltergeist.accessibility.probe", qos: .utility)
  private let pending = Mutex(Pending())
  /// Only touched on `queue`.
  private let session = Mutex<Session?>(nil)
  /// The window the flight in progress acts on (see `GestureTracker`): that
  /// of its last gesture to find one. Only touched on `queue`.
  private let flight = Mutex<Flight?>(nil)
  /// The application's enhanced user interface, turned off for the flight in
  /// progress and turned back on when it is over (`endFlight()`), not between
  /// its gestures. Only touched on `queue`.
  private let suspendedUserInterface = Mutex<EnhancedUserInterface?>(nil)
  private let observer: @Sendable (Event) -> Void

  /// While set, every update is read back and reported — one extra
  /// Accessibility round trip per update, so only on while the inspector is open.
  let isInspecting = Atomic<Bool>(false)

  init(observer: @escaping @Sendable (Event) -> Void) {
    self.observer = observer
  }

  /// Starts a gesture on the window under `pointer` (Accessibility coordinates).
  ///
  /// - Parameters:
  ///   - under: what the window server says is there, which is asked on the
  ///     main thread, by the caller.
  ///   - own: the Poltergeist window among it, if there is one.
  ///   - onSameWindow: the gesture begins in the middle of a flight: act on
  ///     the window the flight already has, not on whatever is under the
  ///     pointer now. Mid-resize the pointer can be well outside the window.
  ///   - run: handed back with `.noWindow`.
  func begin(
    _ gesture: WindowGesture, run: Int, at pointer: CGPoint, under: WindowsUnderPointer,
    own: OwnWindow?, onSameWindow: Bool
  ) {
    let generation = pending.withLock { $0.nextGeneration() }
    queue.async {
      // A flight's begin comes after the last one's `endFlight()`; this is
      // only in case it did not.
      if !onSameWindow { self.restoreUserInterface() }
      let previous = onSameWindow ? self.flight.withLock { $0 } : nil
      let new = self.makeSession(
        gesture, generation: generation, at: pointer, under: under, own: own, continuing: previous)
      if let new {
        self.flight.withLock { $0 = Flight(window: new.window, info: new.info) }
      } else if !onSameWindow {
        self.flight.withLock { $0 = nil }
      }
      self.session.withLock { $0 = new }
      if let new {
        self.observer(.session(new.snapshot(pointer: pointer, actual: new.startFrame)))
      } else {
        self.observer(.noWindow(gesture, run: run))
      }
    }
  }

  /// Follows the pointer. Cheap; safe to call for every mouse-moved event.
  func update(to pointer: CGPoint) {
    let needsScheduling = pending.withLock { pending in
      pending.pointer = pointer
      if pending.isScheduled { return false }
      pending.isScheduled = true
      return true
    }
    if needsScheduling {
      queue.async { self.applyLatest() }
    }
  }

  /// Ends the gesture. Every `begin` that found a window is matched by
  /// exactly one end signal — so the end commands run whenever the begin ones did.
  func end() {
    _ = pending.withLock { $0.nextGeneration() }
    queue.async { self.finish() }
  }

  /// The flight is over (see `GestureTracker`): what was set up for its
  /// window is undone, after the end commands of its last gesture.
  func endFlight() {
    queue.async { self.finishFlight() }
  }

  /// Like `endFlight()`, but returns only once it is done. For app termination.
  func endFlightAndWait() {
    queue.sync { self.finishFlight() }
  }

  /// Like `end()`, but returns only once the end signal and command are done.
  /// For app termination.
  func endAndWait() {
    _ = pending.withLock { $0.nextGeneration() }
    queue.sync { self.finish() }
  }

  /// Reports which of the windows `under` the pointer a gesture would act on, without touching it, for the inspector.
  ///
  /// On a queue of its own: a probe only reads, and one waiting out the
  /// timeout of an application that does not answer must not hold up a
  /// gesture's begin (on the gestures' queue, a begin waited behind it, and
  /// its lookup could run after the gesture was over). After an application
  /// did not answer one, probes rest for `probeRestAfterNoAnswer`, so that a
  /// hung application is not asked ten times a second.
  ///
  /// - Parameter asking: whether the application is asked about its window
  ///   (the inspector's **Ask its app**); otherwise it is told from
  ///   the window server's answer (`AXWindow.listed(_:)`).
  func probe(_ under: WindowsUnderPointer, at pointer: CGPoint, asking: Bool) {
    probeQueue.async {
      guard asking else {
        return self.observer(.probed(under.others.first.map(AXWindow.listed)))
      }
      if let until = self.probesRestUntil.withLock({ $0 }), until > .now() {
        return self.observer(.probed(nil))
      }
      var noAnswer = false
      switch AXWindow.find(under, at: pointer) {
      case .window(let window, let lookup):
        let described = window.describe(lookup: lookup)
        if case .failure(.noAnswer) = described { noAnswer = true }
        self.observer(.probed(try? described.get()))
      case .refused(let failure, _):
        noAnswer = failure == .noAnswer
        self.observer(.probed(nil))
      case .own, .none:
        self.observer(.probed(nil))
      }
      if noAnswer {
        self.probesRestUntil.withLock { $0 = .now() + Self.probeRestAfterNoAnswer }
      }
    }
  }

  /// Until when probes are answered without asking; see `probe(at:)`.
  private let probesRestUntil = Mutex<DispatchTime?>(nil)
  private static let probeRestAfterNoAnswer: DispatchTimeInterval = .seconds(1)

  // MARK: - On the queue

  private func makeSession(
    _ gesture: WindowGesture, generation: Int, at pointer: CGPoint, under: WindowsUnderPointer,
    own: OwnWindow?,
    continuing previous: Flight?
  ) -> Session? {
    let name = gesture.label
    let window: any TargetWindow
    var info: WindowInfo
    if let previous {
      window = previous.window
      // Described afresh where that is possible: the window has changed since.
      // Where it is not, at least its frame is read again.
      if let described = (window as? AXWindow).flatMap({
        try? $0.describe(lookup: previous.info.lookup).get()
      }) {
        info = described
      } else {
        info = previous.info
        info.frame = window.frame ?? info.frame
      }
      traceDetail("\(name): carrying on with the window the flight began with")
    } else if let own {
      // One of our own windows: driven through AppKit, no Accessibility
      // involved (and so no permission needed either).
      window = own
      info = own.info
    } else {
      // tccd is asked afresh (about 5 ms) rather than trusted from the last
      // change it announced: had that announcement been missed, a grant
      // would leave every gesture refused, and a revoke would have
      // applications asked while Poltergeist may not ask them, which they
      // then hold against it (`Permission.application(_:)`).
      Permission.refresh()
      switch AXWindow.find(under, at: pointer) {
      case .window(let found, let lookup):
        switch found.describe(lookup: lookup) {
        case .success(let described):
          (window, info) = (found, described)
        case .failure(let failure):
          let label = Self.applicationLabel(found.processID)
          log("\(name): ignored, the \(label) window could not be read", because: failure)
          return nil
        }
      case .refused(let failure, let processID):
        // Not "no window": there is one, and nothing could move it.
        let outcome =
          switch failure {
          case .withoutPermission, .notChosen: "was not asked"
          case .noAnswer: "could not be read"
          default: "cannot be reached"
          }
        log(
          "\(name): ignored, \(Self.whose(processID)) under the pointer \(outcome)",
          because: failure)
        if failure == .notChosen,
          let bundleIdentifier = processID.flatMap(NSRunningApplication.init(processIdentifier:))?
            .bundleIdentifier
        {
          observer(.notChosen(bundleIdentifier: bundleIdentifier))
        }
        return nil
      case .own:
        // Something of ours that is not a regular window: the menu bar item.
        trace("\(name): ignored, nothing to act on here")
        return nil
      case .none:
        trace("\(name): no window under the pointer")
        return nil
      }
    }
    let label = info.applicationLabel
    if let obstacle = gesture.obstacle(
      isFullScreen: info.isFullScreen, canMove: info.canMove, canResize: info.canResize,
      systemDragIsOn: SystemDragGesture.state.isOn)
    {
      let reason =
        switch obstacle {
        case .fullScreen: "the \(label) window is full screen"
        case .cannotMove: "the \(label) window cannot be moved"
        case .cannotResize: "the \(label) window cannot be resized"
        // Without macOS's setting the drag is an ordinary one, and announcing
        // it would be a lie.
        case .systemDragOff: "macOS native window dragging is turned off"
        }
      trace("\(name): ignored, \(reason)")
      return nil
    }

    // A drag starts by clicking the window, which focuses it; tools that
    // watch for drags check for exactly that — a press *and* this window
    // focused. Our gestures involve no click on the window, so where the
    // gesture asks for it, do the focusing ourselves.
    if gesture.bringsToFront {
      // Outside the trace: its message is only evaluated while someone reads
      // the log, and inside it the window came forward only then.
      let (isFrontmost, failure) = window.focus()
      // A plain line, also for a refusal: one that matters refuses the move
      // or resize too, and that is the error.
      let refused = failure.map { " (Accessibility: \($0.logReason))" } ?? ""
      trace(
        isFrontmost
          ? "\(name): brought the \(label) window to the front\(refused)"
          : "\(name): asked for the \(label) window to come to the front, but \(label) did not become active\(refused)"
      )
    }

    // Before the begin commands: a window manager they call may set a frame
    // of its own, and AeroSpace, for one, turns the attribute back on
    // afterwards if it finds it on. Not for a native move, where macOS does
    // the moving, nor for our own windows, which no Accessibility call reaches.
    // Once per flight, and kept off until it is over: turned back on between
    // two of its gestures, it was on while AeroSpace put the window back into
    // its tile after the first, and the application animated that, so that
    // the window slid into place while the next gesture began.
    if window is AXWindow, gesture.operation != .nativeMove,
      suspendedUserInterface.withLock({ $0 == nil }),
      let suspended = EnhancedUserInterface.suspend(processID: info.processID)
    {
      suspendedUserInterface.withLock { $0 = suspended }
      traceDetail("\(name): enhanced user interface of \(label) off for the flight")
    }

    // The begin command may itself change the window (e.g. make it float in
    // a tiling window manager), so run it first and track from whatever
    // frame the window has afterwards. (For a native move macOS is already
    // dragging and does not wait; the commands run alongside.)
    Signals.emit(event(.begin, gesture: gesture, info: info, frame: info.frame))
    let startFrame = window.frame ?? info.frame
    return Session(
      generation: generation, window: window, info: info, gesture: gesture, startFrame: startFrame,
      startPointer: pointer,
      screen: Session.display(containing: CGPoint(x: startFrame.midX, y: startFrame.midY)),
      plan: FramePlan(gesture: gesture, startFrame: startFrame, startPointer: pointer),
      lastApplied: startFrame)
  }

  private func finish() {
    guard let session = session.withLock({ $0.take() }) else { return }
    // The window's own answer; our last request only if it does not give one.
    let frame = session.window.frame ?? session.lastApplied
    Signals.emit(event(.end, gesture: session.gesture, info: session.info, frame: frame))
    observer(.session(nil))
  }

  private func finishFlight() {
    // After the end commands of the flight's last gesture, as it was turned
    // off before the begin ones of its first.
    restoreUserInterface()
    flight.withLock { $0 = nil }
  }

  private func restoreUserInterface() {
    suspendedUserInterface.withLock { $0.take() }?.restore()
  }

  private func applyLatest() {
    let session = session.withLock { $0 }
    // An application that did not answer is given time before it is asked
    // again: every call would block for the whole timeout. The pointer stays
    // pending, and `isScheduled` set, so this comes back for it. Only for
    // the gesture still going on: the next one's updates do not wait.
    if let session, session.isQuiet, let quietUntil = session.quietUntil,
      pending.withLock({ $0.generation }) == session.generation
    {
      queue.asyncAfter(deadline: quietUntil) { self.applyLatest() }
      return
    }
    let pointer = pending.withLock { pending -> CGPoint? in
      pending.isScheduled = false
      // A pointer for a gesture whose session is not made yet stays, for the
      // next update to apply.
      guard pending.generation == session?.generation else { return nil }
      defer { pending.pointer = nil }
      return pending.pointer
    }
    guard let pointer, var session else { return }
    let window = session.window

    /// Reports how a call went; false if the application did not answer, and
    /// so the rest of this update is not worth waiting for.
    func went(_ failure: AccessibilityFailure?) -> Bool {
      report(failure, in: &session)
      guard failure == .noAnswer else { return true }
      session.quietUntil = .now() + Self.quietAfterNoAnswer
      return false
    }

    if let plan = session.plan {
      // The calls the plan asks for, in order, until one goes unanswered.
      guard let step = plan.step(to: pointer, after: session.lastApplied) else { return }
      var answered = true
      if step.setsPosition { answered = went(window.setPosition(step.target.origin)) }
      if answered, step.setsSize { answered = went(window.setSize(step.target.size)) }
      // The application may refuse the size (minimum size, size
      // increments): keep the fixed point pinned regardless.
      if answered, step.readsBackSize {
        switch window.readSize() {
        case .success(let actual):
          if let origin = plan.correctedOrigin(for: actual, asked: step.target) {
            answered = went(window.setPosition(origin))
          }
        case .failure(let failure):
          // A size that cannot be read leaves the window as it was set. Only
          // an application that did not answer is a reason to stop.
          if failure == .noAnswer { answered = went(failure) }
        }
      }
      if answered {
        session.lastApplied = step.target
      } else {
        retryAfterQuiet(pointer, for: session)
      }
    } else {
      // A native move. Watch only: macOS is moving the window. One of our
      // own windows has to be asked where it is now (so the end signal
      // reports the right frame); other windows only for the inspector,
      // when it is told.
      (window as? OwnWindow)?.refresh()
    }

    // The inspector is told at its own pace, not the pointer's: each report
    // reads the frame back from the application, a round trip the gesture
    // waits for, and redraws the inspector on the main thread, which also
    // carries the pointer events. An update not told about yet is told
    // once the interval is over, so the last one is never missed.
    var progress: SessionSnapshot?
    var reportAt: DispatchTime?
    // Not read back from an application that has just not answered.
    if isInspecting.load(ordering: .relaxed), !session.isQuiet {
      let due = session.lastReport.map { $0 + Self.reportInterval } ?? .now()
      if due <= .now() {
        progress = makeReport(&session, pointer: pointer)
      } else {
        session.unreportedPointer = pointer
        if !session.isReportScheduled {
          session.isReportScheduled = true
          reportAt = due
        }
      }
    }
    // Only `finish()` and `begin` change it, on this queue: it is still there.
    let updated = session
    self.session.withLock { $0 = updated }
    if let progress { observer(.session(progress)) }
    if let reportAt {
      let generation = updated.generation
      queue.asyncAfter(deadline: reportAt) { self.reportUnreported(generation) }
    }
  }

  /// How often the inspector is told how a gesture is going.
  private static let reportInterval: DispatchTimeInterval = .milliseconds(33)

  /// What the inspector is told, with the frame read back from the
  /// application; for a native move that is the one place it is read.
  private func makeReport(_ session: inout Session, pointer: CGPoint) -> SessionSnapshot {
    session.lastReport = .now()
    session.unreportedPointer = nil
    let actual = session.window.frame
    if session.plan == nil, let actual { session.lastApplied = actual }
    return session.snapshot(pointer: pointer, actual: actual)
  }

  /// Tells the inspector about the last update it was not told about, if
  /// the gesture is still the one it was for.
  private func reportUnreported(_ generation: Int) {
    guard var session = session.withLock({ $0 }), session.generation == generation else { return }
    session.isReportScheduled = false
    var progress: SessionSnapshot?
    if let pointer = session.unreportedPointer, isInspecting.load(ordering: .relaxed),
      !session.isQuiet
    {
      progress = makeReport(&session, pointer: pointer)
    }
    let updated = session
    self.session.withLock { $0 = updated }
    if let progress { observer(.session(progress)) }
  }

  /// Asks for `pointer` again once the application's quiet is over, unless
  /// a newer pointer is pending by then: it may be the last one the gesture
  /// gets, and a resize from any corner but the bottom-right would leave the
  /// window's fixed corner moved.
  private func retryAfterQuiet(_ pointer: CGPoint, for session: Session) {
    guard let quietUntil = session.quietUntil else { return }
    let needsScheduling = pending.withLock { pending in
      guard pending.generation == session.generation else { return false }
      if pending.pointer == nil { pending.pointer = pointer }
      // One already scheduled waits out the quiet by itself.
      if pending.isScheduled { return false }
      pending.isScheduled = true
      return true
    }
    if needsScheduling {
      queue.asyncAfter(deadline: quietUntil) { self.applyLatest() }
    }
  }

  /// How long an application that did not answer is left alone.
  private static let quietAfterNoAnswer: DispatchTimeInterval = .milliseconds(250)

  /// Logs the first move or resize of a gesture that the window refused. The
  /// gesture goes on: an application that was busy may answer the next one,
  /// and one macOS asks the user about may be allowed a moment later.
  private func report(_ failure: AccessibilityFailure?, in session: inout Session) {
    guard let failure, !session.hasReportedFailure else { return }
    session.hasReportedFailure = true
    let verb = session.gesture.operation == .move ? "move" : "resize"
    log(
      "\(session.gesture.label): could not \(verb) the \(session.info.applicationLabel) window",
      because: failure)
  }

  /// Logs what did not happen and why, with the `AXError` behind it. A
  /// refusal for want of the permission is an error, every time, saying
  /// where to allow Poltergeist; an application that did not answer, a
  /// warning; anything else (a window that is gone), a plain line.
  private func log(_ line: String, because failure: AccessibilityFailure) {
    let line = "\(line) because \(failure.logReason)"
    if failure == .notChosen {
      traceError(
        "\(line). Allow Poltergeist to control it in System Settings → \(PermissionPane.path).")
    } else if failure.wantsThePermission {
      traceError("\(line). Allow Poltergeist in System Settings → \(PermissionPane.path).")
    } else if failure == .noAnswer {
      traceWarning(line)
    } else {
      trace(line)
    }
  }

  /// "the TextEdit window", or "the window" where whose it is is not known.
  private static func whose(_ processID: pid_t?) -> String {
    processID.map { "the \(applicationLabel($0)) window" } ?? "the window"
  }

  /// The application's name, or its process id when it has none.
  static func applicationLabel(_ processID: pid_t) -> String {
    NSRunningApplication(processIdentifier: processID)?.localizedName ?? "pid \(processID)"
  }

  private func event(
    _ phase: GestureEvent.Phase, gesture: WindowGesture, info: WindowInfo, frame: CGRect
  )
    -> GestureEvent
  {
    GestureEvent(
      phase: phase,
      gesture: gesture,
      frame: frame,
      processID: info.processID,
      bundleIdentifier: info.bundleIdentifier,
      windowID: info.windowID,
      windowTitle: info.title
    )
  }
}
