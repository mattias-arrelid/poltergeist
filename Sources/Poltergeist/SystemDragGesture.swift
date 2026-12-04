import Foundation

/// The macOS setting that lets any window be dragged by holding control and
/// command and pressing (mouse button or trackpad) anywhere inside it:
///
///     defaults write -g NSWindowShouldDragOnGesture -bool true
///
/// It is a system feature. A "macOS built-in move" gesture relies on it, so
/// the settings window shows its state there and offers to turn it on.
enum SystemDragGesture {
  static let key = "NSWindowShouldDragOnGesture"

  enum State: Equatable {
    /// Never written. macOS treats this as off.
    case notSet
    case on
    case off

    var isOn: Bool { self == .on }
  }

  /// Reads the current user's global domain, the one `defaults -g` uses.
  static var state: State {
    let value = CFPreferencesCopyValue(
      key as CFString, kCFPreferencesAnyApplication, kCFPreferencesCurrentUser,
      kCFPreferencesAnyHost)
    guard let value else { return .notSet }
    if let bool = value as? Bool { return bool ? .on : .off }
    // `defaults write -g NSWindowShouldDragOnGesture YES` stores a string.
    if let string = value as? String {
      return ["1", "yes", "true"].contains(string.lowercased()) ? .on : .off
    }
    return .off
  }

  /// Turning it off removes the key rather than writing `false`, leaving the
  /// global domain as macOS ships it. Applications read the setting when they
  /// start, so a change applies to applications opened afterwards.
  ///
  /// - Returns: whether the change was written.
  static func set(_ enabled: Bool) -> Bool {
    CFPreferencesSetValue(
      key as CFString, enabled ? kCFBooleanTrue : nil, kCFPreferencesAnyApplication,
      kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    return CFPreferencesSynchronize(
      kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
  }
}
