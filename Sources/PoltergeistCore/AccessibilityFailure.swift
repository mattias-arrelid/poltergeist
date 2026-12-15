/// Why an Accessibility call did not do what was asked.
///
/// Core imports no Accessibility, so the app makes one of these from an
/// `AXError` (`AccessibilityFailure.init?(_:)` in `AXWindow.swift`).
///
/// The app makes the call and reads the answer rather than asking first
/// whether it may (`AXIsProcessTrusted`): from macOS 27.3 a user can let an
/// app control some applications and not others, and only the answer to the
/// call itself says which this one is.
public enum AccessibilityFailure: Error, Equatable, Sendable {
  /// macOS did not let Poltergeist ask (`kAXErrorAPIDisabled`): the
  /// permission is not granted, or not for this application.
  case notPermitted
  /// Nothing was asked: tccd says Poltergeist does not have the permission,
  /// and an application asked then goes on refusing after it is granted.
  /// No `AXError` behind it.
  case withoutPermission
  /// Nothing was asked: on macOS 27.3, under a grant for chosen apps, the
  /// application is not one of them. No `AXError` behind it: asked, it
  /// would refuse (`notPermitted`), or under *Ask First* ask the user in
  /// mid-gesture.
  case notChosen
  /// The application did not answer in time (`kAXErrorCannotComplete`).
  case noAnswer
  /// The window or application is gone (`kAXErrorInvalidUIElement`).
  case gone
  /// The application does not offer this attribute or action: one of
  /// several `AXError`s, kept by its raw value for the log.
  case unsupported(Int32)
  /// The application refused the value (`kAXErrorIllegalArgument`).
  case refused
  /// The attribute has no value (`kAXErrorNoValue`).
  case noValue
  /// Any other `AXError`, by its raw value, for the log.
  case other(Int32)

  /// Completes "… because …" in the log. The app adds the `AXError` behind
  /// it, by name and number (`logReason`).
  public var reason: String {
    switch self {
    case .notPermitted: "macOS does not let Poltergeist control it"
    case .withoutPermission: "Poltergeist does not have the permission"
    case .notChosen: "it is not one of the apps Poltergeist may control"
    case .noAnswer: "it did not answer in time"
    case .gone: "it is gone"
    case .unsupported: "it does not support this"
    case .refused: "it refused the value"
    case .noValue: "it reported no value"
    case .other: "of an Accessibility error"
    }
  }

  /// Whether the user can fix it in System Settings: an error in the log,
  /// saying where.
  public var wantsThePermission: Bool {
    self == .notPermitted || self == .withoutPermission || self == .notChosen
  }
}
