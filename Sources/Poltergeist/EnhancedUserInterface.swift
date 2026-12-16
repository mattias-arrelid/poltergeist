import ApplicationServices

/// An application's `AXEnhancedUserInterface`, turned off for the length of
/// a flight (see `GestureTracker`).
///
/// Assistive software (VoiceOver, Grammarly, …) sets the attribute on an
/// application to say that someone relies on Accessibility. Chromium and
/// Electron applications answer by keeping a full Accessibility tree, and
/// while they do, frames set through Accessibility arrive slowly and are not
/// drawn live: the window trails the pointer. Turned off, the same window
/// follows as smoothly as when dragged by its title bar. AeroSpace, yabai,
/// Rectangle and Swift Shift all do this around their own frame changes.
///
/// Only an attribute that was on is turned off, and only that one is turned
/// back on, so an application nobody had set it on is never touched.
struct EnhancedUserInterface: @unchecked Sendable {  // AXUIElement; stays on the driver's queue
  /// The SDK declares no constant for this attribute.
  private static let attribute = "AXEnhancedUserInterface"
  private let application: AXUIElement

  /// Turns the attribute off for the process, if it is on.
  ///
  /// - Returns: what to call `restore()` on when the flight is over, or
  ///   nil when the attribute was not on.
  static func suspend(processID: pid_t) -> Self? {
    guard let application = try? Permission.application(processID).get(),
      isOn(application) == true
    else { return nil }
    // Electron applies the change and answers "not implemented"
    // (`AXError.notImplemented`)
    // all the same. Go by what the application reads afterwards, not by
    // that answer: trusting it left the attribute off after every gesture.
    AXUIElementSetAttributeValue(application, attribute as CFString, kCFBooleanFalse)
    guard isOn(application) == false else { return nil }
    return Self(application: application)
  }

  /// Turns the attribute back on. The answer is ignored, as above.
  func restore() {
    AXUIElementSetAttributeValue(application, Self.attribute as CFString, kCFBooleanTrue)
  }

  /// Nil when the application does not say.
  private static func isOn(_ application: AXUIElement) -> Bool? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(application, attribute as CFString, &value) == .success,
      let value, CFGetTypeID(value) == CFBooleanGetTypeID()
    else { return nil }
    return CFBooleanGetValue(unsafeDowncast(value, to: CFBoolean.self))
  }
}
