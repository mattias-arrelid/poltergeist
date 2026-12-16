/// Decides everything about gestures: given what was observed, what to do.
///
/// It owns no window, posts no event and reads no clock. Observations go in
/// (`handle`), effects come out, and whoever owns the engine carries them
/// out, in order. That makes every decision — which gesture runs, when the
/// click shield is up, when the virtual press is posted and released, what a
/// real press in the middle of it all means — a matter of plain values, and
/// any sequence of events something a test can replay.
public struct GestureEngine: Sendable {
  /// One thing that was observed. Two sources feed the engine: the event
  /// stream, and a timer that runs while the click shield is up.
  public enum Input: Equatable, Sendable {
    /// The pointer moved, and the event calls it plain movement.
    case pointerMoved
    /// The pointer moved, and the event calls it a drag.
    case pointerDragged
    /// The user pressed.
    case press
    /// The user released.
    case release
    /// A modifier key went down or up.
    case keysChanged
    /// Our own virtual press, coming back as an event.
    case virtualPress
    /// The timer fired.
    case tick(pointerMoved: Bool)
  }

  public enum Effect: Equatable, Sendable {
    case raiseShield
    case lowerShield
    /// Post the virtual press if the shield is certain to catch it, and say
    /// so with `virtualPressPosted()`. Asked for when the gesture begins,
    /// then on every tick until that happens.
    case tryVirtualPress
    /// The virtual press is over; post a release if the ending says so.
    case endVirtualPress(PressState.Ending)
    /// Start a gesture: on the window under the pointer, or on the one the
    /// flight already has.
    case begin(WindowGesture, onSameWindow: Bool)
    /// Follow the pointer.
    case update
    case end
    /// The flight is over (see `GestureTracker`): undo what was set up for
    /// its window, after the end commands of its last gesture.
    case flightOver
  }

  private var tracker = GestureTracker()
  public private(set) var press = PressState()
  public private(set) var isShieldUp = false

  /// Whether the user's press took the place of our virtual one and is still
  /// down. The press it replaced began on the shield, so the shield has to
  /// see this one out — or the app under the pointer gets the end of a press
  /// it never saw begin.
  private var shieldHoldsHandedOverPress = false

  /// The gesture in progress.
  public var active: WindowGesture? { tracker.active }

  /// The number of the last gesture begun: every `.begin` effect counts one
  /// up, so the `.begin` among the effects of one `handle` is run `run`. Two
  /// runs of the same gesture differ in it, where the gestures do not.
  public private(set) var run = 0

  /// The gesture the keys select: the one that runs once the pointer moves
  /// or, failing that, the one a press would start.
  public private(set) var selected: WindowGesture?

  /// Whether the pointer's movement can matter before the next key or press:
  /// a gesture runs or is ready to begin, or a press of ours is under way.
  /// Otherwise whoever feeds the engine need not listen for it: gestures
  /// begin on movement, but only with their keys already held.
  public var needsPointer: Bool {
    selected != nil || active != nil || isShieldUp || press.virtual != .none
  }

  public init() {}

  /// - Parameters:
  ///   - held: the modifier keys held, as of this observation.
  ///   - systemReportsPress: whether the system says there is a press right
  ///     now. True during our own virtual press too.
  public mutating func handle(
    _ input: Input, held: ModifierSet, systemReportsPress: Bool, gestures: [WindowGesture],
    enabled: Bool
  ) -> [Effect] {
    // The press and release events are the authority on the press for
    // themselves; for everything else, the system is asked.
    var pointerMoved = false
    var pressed = systemReportsPress
    switch input {
    case .pointerMoved:
      pointerMoved = true
    case .pointerDragged:
      press.observe(.drag)
      pointerMoved = true
      pressed = true
    case .press:
      press.observe(.press)
      pressed = true
    case .release:
      press.observe(.release)
      pressed = false
    case .keysChanged:
      break
    case .virtualPress:
      // Not the user's doing: noted, and nothing follows from it.
      press.observe(.virtualPress)
      return []
    case .tick(let moved):
      pointerMoved = moved
    }
    // A real press in the middle of a virtual-press gesture hands over to
    // the press-and-hold gesture on the same keys, if there is one.
    let userPressed = press.userIsPressing(systemReportsPress: pressed)
    if !userPressed { shieldHoldsHandedOverPress = false }

    var effects: [Effect] = []
    let armed = enabled ? WindowGesture.catchingPress(with: held, in: gestures) : nil
    // Up before a press can happen: as soon as the keys of a gesture that
    // takes a real press are held.
    if armed != nil { raiseShield(&effects) }

    let actions = tracker.handle(
      held: held, gestures: gestures, enabled: enabled, pointerMoved: pointerMoved,
      pressed: userPressed)
    for action in actions {
      switch action {
      case .begin(let gesture):
        begin(gesture, onSameWindow: false, &effects)
      case .beginOnSameWindow(let gesture):
        begin(gesture, onSameWindow: true, &effects)
      case .update:
        effects.append(.update)
      case .end:
        // Release first: tools watching the drag settle on the release, and
        // the end commands should find them settled.
        endVirtualPress(&effects)
        effects.append(.end)
      case .flightOver:
        effects.append(.flightOver)
      }
    }

    // A virtual press the shield was not yet ready for is tried again on
    // each tick, moving or not, and not on every event as well: each try
    // asks the window server on the main thread.
    if case .tick = input, press.virtual == .pending, !effects.contains(.tryVirtualPress) {
      effects.append(.tryVirtualPress)
    }

    // The shield stays while a press that we must catch is possible or in
    // progress, and goes once nothing needs it any more.
    let needsShield =
      armed != nil || tracker.active?.catchesPress == true || tracker.holdsPress
      || press.virtual != .none || shieldHoldsHandedOverPress
    if needsShield {
      raiseShield(&effects)
    } else if isShieldUp {
      isShieldUp = false
      effects.append(.lowerShield)
    }
    selected = tracker.selected ?? armed
    return effects
  }

  /// The virtual press asked for with `tryVirtualPress` was posted.
  public mutating func virtualPressPosted() {
    press.virtualPosted()
  }

  /// `gesture` found nothing to act on: no window under the pointer, or one
  /// that cannot be reached, moved or resized. A virtual press it asked for
  /// has no purpose, so it is not posted, or is released if it was. The
  /// gesture stays the active one until its keys change, as it would with a
  /// window.
  ///
  /// The window driver answers from its own queue, so by the time it does
  /// another gesture may be running — another run of the same gesture among
  /// them; that one is left alone.
  ///
  /// - Parameter run: the `run` the gesture began as.
  public mutating func foundNoWindow(run: Int) -> [Effect] {
    guard run == self.run, tracker.active != nil else { return [] }
    var effects: [Effect] = []
    endVirtualPress(&effects)
    return effects
  }

  /// Ends whatever is going on — for quitting, and for standing down while
  /// the app's own menu is open. Nothing is left held or up afterwards.
  public mutating func stop() -> [Effect] {
    var effects: [Effect] = []
    endVirtualPress(&effects)
    if tracker.active != nil { effects.append(.end) }
    if tracker.isInFlight { effects.append(.flightOver) }
    if isShieldUp { effects.append(.lowerShield) }
    // The count goes on: a driver's late answer about a run before the stop
    // must not match a run after it.
    let run = run
    self = GestureEngine()
    self.run = run
    return effects
  }

  private mutating func begin(
    _ gesture: WindowGesture, onSameWindow: Bool, _ effects: inout [Effect]
  ) {
    run += 1
    if gesture.press == .virtual {
      raiseShield(&effects)
      press.wantVirtual()
      effects.append(.tryVirtualPress)
    }
    effects.append(.begin(gesture, onSameWindow: onSameWindow))
  }

  private mutating func endVirtualPress(_ effects: inout [Effect]) {
    let ending = press.endVirtual()
    if ending == .handedOver { shieldHoldsHandedOverPress = true }
    if ending != .nothing { effects.append(.endVirtualPress(ending)) }
  }

  private mutating func raiseShield(_ effects: inout [Effect]) {
    guard !isShieldUp else { return }
    isShieldUp = true
    effects.append(.raiseShield)
  }
}
