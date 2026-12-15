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

  /// The Commands row's description: how commands run, and whether those
  /// on begin are waited for, which depends on who moves the window.
  var commandsDescription: String {
    "Run in order through /bin/sh, with the window in $POLTERGEIST_WINDOW_ID, "
      + "$POLTERGEIST_PID, … "
      + (operation == .nativeMove
        ? "Those on begin run as the drag starts; macOS does not wait for them."
        : "Those on begin finish before the window starts following the pointer.")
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

  /// Under the permission row while the permission is missing: that nothing
  /// works without it, and how to give it. Where macOS shows no dialog of
  /// its own (27.3), how to add Poltergeist in the pane, as the pane has it
  /// (measured on 26C62), and what each choice there means. The button
  /// comes first: its ask is what lists Poltergeist under Recently
  /// Requested (`PermissionStep.askAndOpenSettings`); opened by hand, the
  /// pane does not offer it.
  ///
  /// - Parameter step: what the button above does, and so what it is called.
  func missingExplanation(for step: PermissionStep) -> String {
    switch self {
    case .deviceControlAndDataAccess:
      "Gestures will not work at all until you give Poltergeist permission to control other "
        + "apps. "
        + (step == .ask
          ? "Click Request Access… above and follow what macOS shows."
          : "Click Open System Settings above, and turn Poltergeist on in the list.")
    case .systemAndAppProtectionOverride:
      "Gestures will not work at all until you give Poltergeist permission to control one or "
        + "more apps. Click Open System Settings above, then + under the list, and pick "
        + "Poltergeist under Recently Requested. Override System Protections lets Poltergeist "
        + "control any app. Choose Apps limits it to the apps you pick, and prevents "
        + "Poltergeist from performing virtual button presses."
    }
  }
}

// MARK: - Inspector

/// The settings window's rows under the permission, on macOS 27.3.
enum PermissionText {
  /// Under the permission row while Poltergeist may control chosen apps
  /// only: what that costs, and the way to all apps. Poltergeist is made to
  /// move any window, so this nudges rather than reassures.
  static let chosenAppsExplanation =
    "Gestures work on the windows of the apps you have granted Poltergeist access to control, "
    + "and do nothing in other apps. Gestures with a virtual press also don't play well with "
    + "window managers such as AeroSpace: they can't tell that Poltergeist is moving or "
    + "resizing the window, and may put it back when you let go.\n\n"
    + "Poltergeist works best when you grant it access to control all apps. To do so, remove "
    + "Poltergeist from the list in System Settings, add it again, and choose Override System "
    + "Protections."

  /// The settings row for an app a gesture was refused on under a grant for
  /// chosen apps.
  static func refusedAppExplanation(_ name: String) -> String {
    "You have not granted Poltergeist access to control \(name), or it is set to Ask First and "
      + "you clicked Not Now. In System Settings, click ⓘ beside Poltergeist, add \(name) with "
      + "+ if it is not there, and set it to Always."
  }
}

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

  static func permissionHelp(grant: PermissionGrant, pane: PermissionPane) -> String {
    switch grant {
    case .all:
      "Allowed. Gestures can move and resize other apps' windows."
    case .chosenApps:
      "Chosen apps only. Gestures move and resize the windows of the apps chosen for "
        + "Poltergeist in System Settings → \(pane.path), and do nothing to others."
    case .none:
      "Not allowed. Gestures do nothing to other apps' windows. To allow it, allow "
        + "Poltergeist in System Settings → \(pane.path)."
    }
  }

  static func postEventsHelp(isAllowed: Bool, grant: PermissionGrant, pane: PermissionPane)
    -> String
  {
    if isAllowed { return "Allowed. Poltergeist can perform virtual button presses for you." }
    if grant == .chosenApps {
      return
        "Not allowed. Poltergeist can perform virtual button presses for you only when you have "
        + "granted it access to control all apps. Gestures with a virtual press still work, but "
        + "a window manager such as AeroSpace may put the window back when you let go."
    }
    return "Not allowed. Gestures with a virtual press may not work: the press Poltergeist "
      + "makes for you may never arrive. Other gestures are not affected. To allow it, "
      + "allow Poltergeist in System Settings → \(pane.path)."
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
    if lookup == .windowListOnly { return "— its application not asked" }
    if isFullScreen { return "nothing — full screen" }
    let abilities = [canMove ? "move" : nil, canResize ? "resize" : nil].compactMap { $0 }
    return abilities.isEmpty ? "nothing — fixed window" : abilities.joined(separator: ", ")
  }
}

extension GestureDiagramContent {
  /// The diagram's tooltip: what each mark in it means, only for the marks
  /// it has.
  var legend: String {
    let scene: GestureScene
    switch self {
    case .scene(let still): scene = still
    // The still has every mark the demo has: keys and press held, a resize's
    // corners.
    case .demo(let demo, _): scene = demo.scene(at: GestureDemo.stillTime)
    }
    guard scene.isActive else { return "No gesture yet." }
    var lines = [
      "Keys, Press, Commands: grey where this gesture uses one; filled while held, "
        + "or as its commands start."
    ]
    switch scene.press {
    case .none: break
    case .real: lines.append("Filled circle under the pointer: your press.")
    case .virtual:
      lines.append("Dashed circle under the pointer: the press Poltergeist holds for you.")
    }
    if scene.dragged != nil {
      lines.append("Filled dot: the corner that follows the pointer.")
      lines.append(
        scene.isAroundCenter
          ? "Ring: the center, which stays in place."
          : "Ring: the corner that stays in place.")
    }
    if scene.screen != nil {
      lines.append("Outline: the screen the window began on.")
    }
    return lines.joined(separator: "\n")
  }
}

extension CGRect {
  var center: CGPoint { CGPoint(x: midX, y: midY) }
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

extension GestureWarning {
  /// - Parameter clashesWith: titles of the other enabled gestures with the
  ///   same keys: the same sentence on every gesture involved, whatever
  ///   their order.
  func message(clashesWith: [String]) -> String {
    switch self {
    case .noKeys: "Inactive until you assign at least one key."
    case .clash:
      "Same keys as \(clashesWith.map { "“\($0)”" }.joined(separator: " and ")). Only the "
        + "first of them in the list will fire."
    case .nativeDragOff: "Does nothing yet: macOS native window dragging is turned off."
    case .nativeDragKeys:
      "Same keys as macOS native window dragging (⌃⌘ with a press), which is turned on. "
        + "Holding them will trigger this gesture too."
    case .virtualPressNeedsAllApps:
      "The gesture works, but a window manager such as AeroSpace may put the window back "
        + "when you let go: Poltergeist can perform virtual button presses for you only when "
        + "you have granted it access to control all apps. To do so, remove Poltergeist from the list in System Settings, add it again, "
        + "and choose Override System Protections."
    }
  }
}

extension GestureEvent.Phase {
  /// As the preview's command caps say it.
  var displayName: String {
    switch self {
    case .begin: "begin"
    case .end: "end"
    }
  }
}
