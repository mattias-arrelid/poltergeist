/// How far the permission goes.
public enum PermissionGrant: UInt8, Equatable, Sendable {
  /// Not granted: no application is asked anything.
  case none
  /// Granted for the applications the user chose in System Settings
  /// ("Choose Apps"). Which ones is asked per application
  /// (`AXIsProcessTrustedWithOptions` with a target) before it is asked
  /// anything else.
  case chosenApps
  /// Granted for every application.
  case all

  /// - Parameters:
  ///   - isAllowedForAll: tccd's answer for the permission. Under a grant for
  ///     chosen apps it is no (measured on 27.3, 26C62).
  ///   - isListed: whether Poltergeist is in the list in System Settings.
  ///     The list has no switch, so an entry tccd says no to is a grant for
  ///     chosen apps (possibly none yet).
  public init(isAllowedForAll: Bool, isListed: Bool?) {
    if isAllowedForAll {
      self = .all
    } else if isListed == true {
      self = .chosenApps
    } else {
      self = .none
    }
  }

  /// Whether other applications may be asked anything at all.
  public var mayAsk: Bool { self != .none }

  /// Whether a virtual press can arrive. Under a grant for chosen apps macOS
  /// drops it: it is posted onto Poltergeist's own click shield, and
  /// Poltergeist cannot be one of its own chosen apps (measured on 27.3,
  /// 26C62). Without the permission it is not posted at all.
  public var virtualPressArrives: Bool { self == .all }
}

/// What to do about an application a gesture was refused on because
/// Poltergeist may not control it (a grant for chosen apps), and when: only once the gesture is over and nothing of it is on screen.
///
/// macOS is asked at every refusal (the target check with its prompt
/// option): for an app set to *Ask First* it shows its own prompt, for one
/// not chosen nothing. Neither macOS nor tccd tells the two apart before the
/// user answers (measured on 26C62), so the first refusal on an app says so
/// in a message on screen, and settings opens only at the second, once per
/// launch: someone who allowed it at
/// macOS's prompt never sees it, and someone who chose apps on purpose is
/// not asked at every slip onto another one.
public struct ChosenAppsOffer: Sendable {
  public enum Step: Equatable, Sendable {
    /// Ask macOS, which may show its prompt.
    case ask(String)
    /// Ask macOS, and say on screen that the application is not allowed.
    case askAndNotify(String)
    /// Ask macOS, and open settings at the permission, offering to allow it.
    case askAndOffer(String)
  }

  private var refusals: [String: Int] = [:]
  private var offered: Set<String> = []
  private var waiting: String?

  public init() {}

  /// A gesture was refused because Poltergeist may not control the
  /// application with `bundleIdentifier`.
  public mutating func refused(_ bundleIdentifier: String) {
    refusals[bundleIdentifier, default: 0] += 1
    waiting = bundleIdentifier
  }

  /// What to do now, if anything: only while no gesture runs and the click
  /// shield is down.
  public mutating func take(isQuiet: Bool) -> Step? {
    guard isQuiet, let waiting else { return nil }
    self.waiting = nil
    if refusals[waiting, default: 0] >= 2, !offered.contains(waiting) {
      offered.insert(waiting)
      return .askAndOffer(waiting)
    }
    return refusals[waiting] == 1 ? .askAndNotify(waiting) : .ask(waiting)
  }
}
