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
  /// The application did not answer in time (`kAXErrorCannotComplete`).
  case noAnswer
  /// The window or application is gone (`kAXErrorInvalidUIElement`).
  case gone
  /// The application does not offer this attribute or action.
  case unsupported
  /// The application refused the value (`kAXErrorIllegalArgument`).
  case refused
  /// The attribute has no value (`kAXErrorNoValue`).
  case noValue
  /// Any other `AXError`, by its raw value, for the log.
  case other(Int32)

  /// Completes "… because …" in the log.
  public var reason: String {
    switch self {
    case .notPermitted: "macOS does not let Poltergeist control it"
    case .noAnswer: "it did not answer in time"
    case .gone: "it is gone"
    case .unsupported: "it does not support this"
    case .refused: "it refused the value"
    case .noValue: "it reported no value"
    case .other(let code): "of Accessibility error \(code)"
    }
  }
}
