import CoreGraphics
import PoltergeistCore

// How the settings window and the inspector word things. (Logs and command
// line output use the preference spellings instead.)

extension WindowGesture.Operation {
  var displayName: String {
    switch self {
    case .move: "Move"
    case .resize: "Resize"
    case .nativeMove: "macOS built-in move"
    }
  }
}

extension Press {
  var displayName: String {
    switch self {
    case .none: "None"
    case .held: "Press and hold"
    case .virtual: "Virtual"
    }
  }

  /// One part of a gesture's summary.
  var phrase: String {
    switch self {
    case .none: "no press"
    case .held: "press and hold"
    case .virtual: "virtual press"
    }
  }
}

extension ResizeMode {
  /// Completes "Resizes …".
  var phrase: String {
    switch self {
    case .free: "freely"
    case .symmetric: "around the center"
    case .aspectRatio: "keeping the aspect ratio"
    }
  }
}

extension Corner {
  var displayName: String {
    switch self {
    case .topLeft: "top-left corner"
    case .topRight: "top-right corner"
    case .bottomLeft: "bottom-left corner"
    case .bottomRight: "bottom-right corner"
    }
  }
}

extension ModifierSet {
  /// The key cap of each modifier. fn has none, so it is written out.
  static let keyCaps: [ModifierSet: String] = [
    .fn: "fn", .control: "⌃", .option: "⌥", .command: "⌘", .shift: "⇧",
  ]

  /// The key caps, in the order of `ordered`: "fn ⌃ ⌥".
  var symbols: String {
    Self.ordered.filter { contains($0.modifier) }
      .map { Self.keyCaps[$0.modifier] ?? $0.name }
      .joined(separator: " ")
  }
}

extension WindowGesture {
  /// "Resize with fn ⌃ ⌥".
  var title: String { title(keys: modifiers.symbols) }

  /// The title for VoiceOver, which reads key caps out as the shapes they
  /// are ("up arrowhead"): "Resize with fn control option".
  var spokenTitle: String { title(keys: modifiers.names.joined(separator: " ")) }

  /// The settings row's second line: what the gesture does, always in full — defaults included — so every
  /// row reads the same way.
  var summary: String {
    var parts: [String] = []
    switch operation {
    case .move:
      parts.append("Moves the window under the pointer")
    case .nativeMove:
      parts.append("macOS moves the window while you drag it")
    case .resize:
      let corner =
        resizeFromNearestCorner ? "the nearest corner" : "the bottom-right corner"
      parts.append("Resizes from \(corner), \(resizeMode.phrase)")
    }
    // A macOS built-in move has neither option: macOS decides both.
    if operation != .nativeMove {
      parts.append(press.phrase)
      parts.append(bringsToFront ? "brings to front" : "not brought to front")
    }
    let commands = commands.filter { !$0.command.isEmpty }.count
    if commands > 0 { parts.append(commands == 1 ? "runs 1 command" : "runs \(commands) commands") }
    return parts.joined(separator: " · ")
  }

  /// The explanation under an expanded gesture: the settings section's
  /// footer.
  var caption: String {
    var parts: [String] = []
    if operation == .nativeMove {
      parts.append(
        "macOS moves the window: hold ⌃⌘, press and hold anywhere in a window, and drag. "
          + "Poltergeist announces the drag's begin and end like any other gesture.")
    }
    if catchesPress {
      parts.append(
        "Press: a press is the mouse button or the trackpad held down. This is for "
          + "interoperability with tools that only react to a window being moved or resized "
          + "during a press, such as tiling window managers. "
          + (press == .held
            ? "You press and hold yourself; Poltergeist catches the press, so the app under "
              + "the pointer never sees a click. "
            : "You perform the gesture without pressing anything; every other app on the "
              + "system sees a press. ")
          + "Such tools usually also need the window to be the focused one, so “Bring the "
          + "window to the front” is turned on with a press; turn it off if yours does not.")
    }
    parts.append(
      "Commands run in order through /bin/sh and get the window as $POLTERGEIST_WINDOW_ID, "
        + "$POLTERGEIST_PID, … "
        + (operation == .nativeMove
          ? "Those set to “On begin” run as the drag starts; macOS does not wait for them."
          : "Those set to “On begin” finish before the window starts following the pointer."))
    return parts.joined(separator: "\n\n")
  }

  private func title(keys: String) -> String {
    if operation == .nativeMove { return "\(operation.displayName) with \(keys) and a press" }
    guard !keys.isEmpty else { return "\(operation.displayName) — no keys chosen" }
    return press == .held
      ? "\(operation.displayName) with \(keys) and a press"
      : "\(operation.displayName) with \(keys)"
  }
}

extension PermissionPane {
  /// Under the permission row of the settings window.
  var explanation: String {
    "Poltergeist moves and resizes other apps' windows with the permission in "
      + "System Settings → \(path)."
  }

  /// Next to the app's icon, while the permission is missing. Says which
  /// list, and that the icon is what to drag: "drag Poltergeist" read as
  /// something to find elsewhere.
  var dragInstruction: String {
    "If Poltergeist is not in the \(name) list in System Settings, drag this icon into it."
  }

  /// The icon's tooltip and VoiceOver hint.
  var dragHint: String {
    "Drag into the \(name) list in System Settings"
  }
}

// MARK: - Inspector

enum InspectorText {
  static func point(_ point: CGPoint) -> String {
    "\(Int(point.x.rounded())), \(Int(point.y.rounded()))"
  }

  static func rect(_ rect: CGRect) -> String {
    "\(point(rect.origin))  \(Int(rect.width.rounded()))×\(Int(rect.height.rounded()))"
  }

  /// The *State* row.
  static func state(active: WindowGesture?, selected: WindowGesture?, hasSession: Bool) -> String {
    guard let active else {
      return selected == nil ? "idle" : "armed — waiting for pointer movement"
    }
    guard hasSession else {
      return "\(active.operation.rawValue) requested, no usable window"
    }
    return switch active.operation {
    case .move: "moving"
    case .resize: "resizing"
    case .nativeMove: "macOS is moving the window"
    }
  }

  // The permissions' tooltips: what the user can and cannot do, in plain
  // words, and where to change it.

  static func permissionHelp(isGranted: Bool, pane: PermissionPane) -> String {
    isGranted
      ? "Allowed. Gestures can move and resize other apps' windows."
      : "Not allowed. Gestures do nothing to other apps' windows. To allow it, turn "
        + "Poltergeist on in System Settings → \(pane.path)."
  }

  static func postEventsHelp(isAllowed: Bool, pane: PermissionPane) -> String {
    isAllowed
      ? "Allowed. Gestures with a virtual press can press for you."
      : "Not allowed. Gestures with a virtual press may not work: the press Poltergeist "
        + "makes for you may never arrive. Other gestures are not affected. To allow it, "
        + "turn Poltergeist on in System Settings → \(pane.path)."
  }

  static func inputMonitoringHelp(isAllowed: Bool) -> String {
    isAllowed
      ? "Allowed. Poltergeist does not need it so far."
      : "Not allowed. Nothing is lost: Poltergeist sees your keys without it. If a gesture "
        + "ever does not start when you hold its keys, allowing it in System Settings → "
        + "Privacy & Security → Input Monitoring may help."
  }
}

extension WindowInfo {
  /// "Safari (com.apple.Safari)", or the pid where there is neither.
  var applicationDescription: String {
    [applicationName, bundleIdentifier.map { "(\($0))" }]
      .compactMap { $0 }.joined(separator: " ").ifEmpty("pid \(processID)")
  }

  /// What a gesture can do with the window: the *Can* row.
  var capabilities: String {
    if isFullScreen { return "nothing — full screen" }
    let abilities = [canMove ? "move" : nil, canResize ? "resize" : nil].compactMap { $0 }
    return abilities.isEmpty ? "nothing — fixed window" : abilities.joined(separator: ", ")
  }
}

extension SessionSnapshot {
  /// How far the pointer has come since the gesture began.
  var pointerDelta: String {
    let dx = Int((pointer.x - startPointer.x).rounded())
    let dy = Int((pointer.y - startPointer.y).rounded())
    return "\(dx), \(dy)"
  }

  /// The frame the application took, and whether it refused the size asked
  /// for; nil if it was not read back.
  var actualDescription: String? {
    guard let actualFrame else { return nil }
    let refused = !ResizeGeometry.took(actualFrame.size, asked: targetFrame.size)
    return InspectorText.rect(actualFrame) + (refused ? "  (size refused)" : "")
  }
}

extension String {
  /// The string, or `fallback` where it is empty.
  func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
