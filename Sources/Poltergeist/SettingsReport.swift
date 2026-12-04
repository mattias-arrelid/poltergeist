import PoltergeistCore

/// The preferences as the app understands them, as text: what
/// `Poltergeist --print-settings` prints and what the inspector's
/// **Copy** menu copies as settings. For checking the effect of a
/// `defaults write`, and for bug reports, which is why macOS's answers about
/// the permissions follow.
enum SettingsReport {
  @MainActor
  static func text(for settings: AppSettings) -> String {
    text(
      enabled: settings.enabled, showMenuBarIcon: settings.showMenuBarIcon,
      showInDock: settings.showInDock, systemDrag: SystemDragGesture.state,
      gestures: settings.gestures, invalidGestureCount: settings.invalidGestureCount)
      + "\npermissions:\n" + Permission.report.map { "  \($0)" }.joined(separator: "\n")
  }

  static func text(
    enabled: Bool, showMenuBarIcon: Bool, showInDock: Bool, systemDrag: SystemDragGesture.State,
    gestures: [WindowGesture], invalidGestureCount: Int
  ) -> String {
    var lines = [
      "enabled: \(enabled)",
      "showMenuBarIcon: \(showMenuBarIcon)",
      "showInDock: \(showInDock)",
      "macOS \(SystemDragGesture.key): \(systemDrag)",
      "gestures:",
    ]
    let conflicts = WindowGesture.conflicts(in: gestures)
    for (index, gesture) in gestures.enumerated() {
      var line = "  \(gesture.label)"
      if gesture.operation == .resize {
        line += gesture.resizeFromNearestCorner ? ", nearest corner" : ", bottom-right corner"
        if gesture.resizeMode != .free { line += ", \(gesture.resizeMode.rawValue)" }
      }
      if gesture.bringsToFront { line += ", brings the window to the front" }
      if !gesture.isEnabled {
        line += "  [disabled]"
      } else if gesture.modifiers.isEmpty {
        line += "  [never fires: no keys]"
      } else if let first = conflicts[index]?.min(), first < index {
        // Of gestures with the same keys, the first in the list wins.
        line += "  [never fires: same keys as gesture \(first + 1)]"
      }
      lines.append(line)
      for command in gesture.commands {
        let text = command.command.isEmpty ? "(empty)" : command.command
        lines.append("    on \(command.phase.rawValue): \(text)")
      }
    }
    if invalidGestureCount > 0 {
      lines.append("warning: \(invalidGestureCount) invalid gesture(s) ignored")
    }
    return lines.joined(separator: "\n")
  }
}
