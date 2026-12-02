/// What is known about the press — the mouse button or trackpad held down —
/// while gestures run: Poltergeist's own virtual press, and the user's real
/// one.
///
/// Telling the two apart takes care. While the virtual press is held, macOS
/// reports the button as down whoever is pressing, and sends no press event
/// when the user presses too. The real press shows only in how the pointer's
/// movement arrives: as plain movement while only the virtual press is held,
/// as a drag once the user is pressing as well. (Measured, with a mouse and
/// with a trackpad.)
public struct PressState: Equatable, Sendable {
  public enum Virtual: Equatable, Sendable {
    case none
    /// Wanted, but not yet posted: it must wait until it is certain to land
    /// on the click shield.
    case pending
    case down
  }

  /// An event that says something about the press.
  public enum Event: Equatable, Sendable {
    /// The user pressed.
    case press
    /// The user released.
    case release
    /// The pointer moved, and the event calls it a drag.
    case drag
    /// Our own virtual press, coming back to us.
    case virtualPress
  }

  /// What ending the virtual press takes.
  public enum Ending: Equatable, Sendable {
    /// There was none.
    case nothing
    /// It was wanted but never posted.
    case neverStarted
    /// Post a release.
    case release
    /// Post nothing: the user is pressing for real, and a release would tell
    /// the system that *their* press is over. Theirs takes the place of ours.
    case handedOver
  }

  public private(set) var virtual = Virtual.none
  /// Whether the user is pressing, going by the events seen.
  public private(set) var isReal = false
  /// Whether the virtual press has come back as an event. Events arrive in
  /// order, so anything seen before it was sent before the press began.
  private var isVirtualConfirmed = false

  public init() {}

  public mutating func observe(_ event: Event) {
    switch event {
    case .press:
      isReal = true
    case .release:
      isReal = false
    case .drag:
      // Drags still on their way from before the virtual press began belong
      // to a real press that has since ended. Taking one for a new press
      // would hand over to the user (see `Ending.handedOver`) with nobody
      // pressing — and leave the system with a press that never ends.
      if virtual != .down || isVirtualConfirmed { isReal = true }
    case .virtualPress:
      isVirtualConfirmed = true
    }
  }

  /// A gesture with a virtual press began.
  public mutating func wantVirtual() {
    if virtual == .none { virtual = .pending }
  }

  /// The virtual press was posted.
  public mutating func virtualPosted() {
    virtual = .down
    isReal = false
    isVirtualConfirmed = false
  }

  /// The gesture with the virtual press ended.
  public mutating func endVirtual() -> Ending {
    defer { virtual = .none }
    switch virtual {
    case .none: return .nothing
    case .pending: return .neverStarted
    case .down: return isReal ? .handedOver : .release
    }
  }

  /// Whether the user is pressing. The system's answer, except while the
  /// virtual press is held: then the system says yes because of us, and only
  /// the events know.
  public func userIsPressing(systemReportsPress: Bool) -> Bool {
    virtual == .down ? isReal : systemReportsPress
  }
}
