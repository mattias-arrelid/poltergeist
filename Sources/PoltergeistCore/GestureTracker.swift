/// Turns a stream of "these keys are held, there is or is not a press, the
/// pointer did or did not move" observations into begin / update / end actions.
///
/// A *flight* is everything the user does without letting go of the keys
/// they started with. It begins with the first gesture and lasts for as long
/// as that gesture's keys all stay held — while further keys are added and
/// released again, and while a press comes and goes. Each of those changes
/// can end one gesture and begin another; all of them act on the window the
/// flight began with, wherever the pointer has got to by then.
public struct GestureTracker: Sendable {
  public enum Action: Equatable, Sendable {
    /// A gesture's trigger is held and the pointer moved: pick the window under it.
    case begin(WindowGesture)
    /// The same, in the middle of a flight (see `GestureTracker`): carry on
    /// with the window the flight already has.
    case beginOnSameWindow(WindowGesture)
    /// The gesture continues: follow the pointer.
    case update
    /// The trigger was released, changed, or the gesture was disabled.
    case end
    /// The keys the flight began with are no longer all held: what was set up
    /// for the flight's window is undone. After the last gesture's `.end`,
    /// and before the `.begin` of a new flight.
    case flightOver
  }

  /// The gesture in progress, if any.
  public private(set) var active: WindowGesture?

  /// The gesture the keys and the press select, as of the last observation:
  /// the one in progress, or the one that begins once the pointer moves.
  public private(set) var selected: WindowGesture?

  /// The modifiers that were held when the press began, for as long as it
  /// lasts. They decide whether the press is a gesture at all, and — macOS
  /// decides at the press whether a drag is a window drag — whether it is a
  /// native move.
  private var heldAtPress: ModifierSet?

  /// Whether a press is in progress that began as the press of one of our
  /// own gestures (not of a native move). Such a press was caught by the click shield, and
  /// the shield has to stay until the release, whatever the keys do — or the
  /// app under the pointer gets the end of a press it never saw begin.
  public private(set) var holdsPress = false

  /// The keys of the gesture that began the flight in progress, if any.
  private var flightKeys: ModifierSet?

  /// Whether a flight is in progress: its `.flightOver` is still to come.
  public var isInFlight: Bool { flightKeys != nil }

  public init() {}

  /// - Parameters:
  ///   - held: The modifiers currently held, restricted to the ones `ModifierSet` knows.
  ///   - gestures: The configured gestures. The first enabled exact match wins;
  ///     empty sets never match.
  ///   - enabled: Master switch.
  ///   - pointerMoved: Whether this observation is a pointer movement (as opposed
  ///     to a key or button going down or up). Gestures only *begin* on pointer
  ///     movement: pressing fn, control, option one after the other passes
  ///     through "fn+control" on the way, and that must not fire a gesture
  ///     (and its commands) the user never meant. Likewise a click that is
  ///     not followed by a drag is not a gesture.
  ///   - pressed: Whether the mouse button or trackpad is held down.
  /// - Returns: The actions to perform, in order. Going straight from one
  ///   gesture to another (e.g. pressing one more modifier) yields `[.end, .begin]`.
  public mutating func handle(
    held: ModifierSet, gestures: [WindowGesture], enabled: Bool, pointerMoved: Bool = true,
    pressed: Bool = false
  ) -> [Action] {
    if !pressed {
      heldAtPress = nil
    } else if heldAtPress == nil {
      heldAtPress = held
    }

    var flightOver = false
    if let keys = flightKeys, !enabled || !held.isSuperset(of: keys) {
      flightKeys = nil
      flightOver = true
    }

    let match = match(held: held, gestures: gestures, enabled: enabled, pressed: pressed)
    selected = match
    let actions: [Action]
    if !pointerMoved {
      // Key and button changes can only end a gesture.
      if let old = active, old != match {
        active = nil
        actions = [.end]
      } else {
        actions = []
      }
    } else {
      switch (active, match) {
      case (nil, nil): actions = []
      case (nil, let new?): actions = [begin(new)]
      case (.some, nil): actions = [.end]
      case (let old?, let new?): actions = old == new ? [.update] : [.end, begin(new)]
      }
      active = match
    }
    guard flightOver else { return actions }
    // After the flight's last end, before a new flight's begin.
    return actions.first == .end
      ? [.end, .flightOver] + actions.dropFirst() : [.flightOver] + actions
  }

  private mutating func begin(_ gesture: WindowGesture) -> Action {
    if flightKeys != nil { return .beginOnSameWindow(gesture) }
    flightKeys = gesture.modifiers
    return .begin(gesture)
  }

  private mutating func match(
    held: ModifierSet, gestures: [WindowGesture], enabled: Bool, pressed: Bool
  ) -> WindowGesture? {
    holdsPress = false
    guard enabled else { return nil }
    if pressed {
      // The press is ours to act on only if it began with the keys of a
      // gesture that takes one. (Keys that go down in the middle of an
      // ordinary drag in some app must not start anything.)
      guard let heldAtPress, !heldAtPress.isEmpty,
        let atPress = gestures.first(where: {
          $0.isEnabled && $0.requiresPress && $0.modifiers == heldAtPress
        })
      else { return nil }
      // A native move is whatever it was when the press began, until it
      // ends: releasing the keys mid-drag does not stop macOS moving the window.
      if atPress.operation == .nativeMove { return atPress }
      holdsPress = true
      // Our own gestures follow the keys during a press as they do without
      // one: another key is another gesture. No keys is no gesture, here as
      // everywhere: a gesture that has no keys yet must not run.
      guard !held.isEmpty else { return nil }
      return gestures.first {
        $0.isEnabled && $0.requiresPress && $0.operation != .nativeMove && $0.modifiers == held
      }
    }
    // Exact match: holding an extra modifier is a different shortcut, not ours.
    guard !held.isEmpty else { return nil }
    return gestures.first { $0.isEnabled && !$0.requiresPress && $0.modifiers == held }
  }
}
