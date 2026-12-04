import Foundation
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
  /// The key cap for one modifier name: "⌃" for `control`.
  static func symbol(for name: String) -> String {
    switch name {
    case "control": "⌃"
    case "option": "⌥"
    case "command": "⌘"
    case "shift": "⇧"
    default: name
    }
  }

  /// "fn ⌃ ⌥".
  var symbols: String {
    names.map(Self.symbol(for:)).joined(separator: " ")
  }
}

extension WindowGesture {
  /// "Resize with fn ⌃ ⌥".
  var title: String { title(keys: modifiers.symbols) }

  /// The title for VoiceOver, which reads key caps out as the shapes they
  /// are ("up arrowhead"): "Resize with fn control option".
  var spokenTitle: String { title(keys: modifiers.names.joined(separator: " ")) }

  private func title(keys: String) -> String {
    if operation == .nativeMove { return "\(operation.displayName) with \(keys) and a press" }
    guard !keys.isEmpty else { return "\(operation.displayName) — no keys chosen" }
    return press == .held
      ? "\(operation.displayName) with \(keys) and a press"
      : "\(operation.displayName) with \(keys)"
  }
}

extension PermissionPane {
  /// The pane on the macOS this runs on.
  static var current: PermissionPane {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    return PermissionPane(macOSMajor: version.majorVersion, minor: version.minorVersion)
  }

  /// Under the permission row of the settings window.
  var explanation: String {
    "Poltergeist moves and resizes other apps' windows with the permission in "
      + "System Settings → \(path)."
  }
}
