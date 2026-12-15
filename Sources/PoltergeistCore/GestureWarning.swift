/// What needs attention about a gesture: the settings window lists each in
/// the gesture's editor, and marks the gesture in the list.
public enum GestureWarning: Hashable, Sendable {
  /// No keys: it can never begin.
  case noKeys
  /// Other enabled gestures have the same keys: only the first of them in
  /// the list fires.
  case clash
  /// A native move while macOS's own window dragging is off: it does nothing.
  case nativeDragOff
  /// A gesture on ⌃⌘ without a press while macOS's own window dragging is
  /// on: holding the keys sets off both.
  case nativeDragKeys
  /// A virtual press while it cannot arrive (macOS 27.3, Poltergeist allowed
  /// for chosen apps only): the gesture runs without it
  /// (`WindowGesture.runnable`).
  case virtualPressNeedsAllApps

  /// - Parameters:
  ///   - hasClash: whether other enabled gestures have its keys.
  ///   - virtualPressArrives: `PermissionGrant.virtualPressArrives`, or true
  ///     where the permission is missing altogether, which the settings
  ///     window says on its own.
  public static func of(
    _ gesture: WindowGesture, hasClash: Bool, isNativeDragOn: Bool,
    virtualPressArrives: Bool = true
  ) -> [GestureWarning] {
    guard gesture.isEnabled else { return [] }
    var warnings: [GestureWarning] = []
    if gesture.modifiers.isEmpty {
      warnings.append(.noKeys)
    } else if hasClash {
      warnings.append(.clash)
    }
    if gesture.operation == .nativeMove && !isNativeDragOn {
      warnings.append(.nativeDragOff)
    }
    if isNativeDragOn && gesture.usesNativeDragKeys {
      warnings.append(.nativeDragKeys)
    }
    if !virtualPressArrives && gesture.press == .virtual && gesture.operation != .nativeMove {
      warnings.append(.virtualPressNeedsAllApps)
    }
    return warnings
  }

  /// Whether it is settled by allowing Poltergeist for every application in
  /// System Settings.
  public var wantsAllApps: Bool { self == .virtualPressNeedsAllApps }

  /// Where it is settled by macOS's native window dragging: turned on
  /// (true) or off (false). Nil where it is settled in the gesture itself.
  public var turnsNativeDrag: Bool? {
    switch self {
    case .noKeys, .clash, .virtualPressNeedsAllApps: nil
    case .nativeDragOff: true
    case .nativeDragKeys: false
    }
  }
}
