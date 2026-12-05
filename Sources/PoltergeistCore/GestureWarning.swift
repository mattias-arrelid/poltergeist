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

  /// - Parameter hasClash: whether other enabled gestures have its keys.
  public static func of(
    _ gesture: WindowGesture, hasClash: Bool, isNativeDragOn: Bool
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
    return warnings
  }

  /// Where it is settled by macOS's native window dragging: turned on
  /// (true) or off (false). Nil where it is settled in the gesture itself.
  public var turnsNativeDrag: Bool? {
    switch self {
    case .noKeys, .clash: nil
    case .nativeDragOff: true
    case .nativeDragKeys: false
    }
  }
}
