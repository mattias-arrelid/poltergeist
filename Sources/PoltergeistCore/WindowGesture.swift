extension RawRepresentable where Self: CaseIterable, RawValue == String {
  /// Parses the preference spelling, case-insensitively.
  init?(preferenceName: String) {
    guard
      let match = Self.allCases.first(where: {
        $0.rawValue.lowercased() == preferenceName.lowercased()
      })
    else { return nil }
    self = match
  }
}

/// What a move or resize gesture does about a press.
///
/// A *press* is the mouse button, or the trackpad, held down — "click and
/// hold" on one, "tap and hold" on the other. One word for both.
///
/// Poltergeist's gestures need no click. But other tools — tiling window
/// managers above all — only accept that a window is being moved or resized
/// during a press, and undo anything else. The two other modes exist for them.
public enum Press: String, Sendable, CaseIterable {
  /// Click-free: hold the keys, move the pointer.
  case none
  /// Hold the keys, press and hold, drag. The press is caught by
  /// Poltergeist, so the app under the pointer never sees a click.
  case held
  /// Press-free for the user, but Poltergeist holds a virtual press for the
  /// duration, so that to everyone else it looks like a drag.
  case virtual
}

/// How a resize gesture turns pointer movement into a new size.
public enum ResizeMode: String, Sendable, CaseIterable {
  /// The dragged corner follows the pointer; the opposite corner stays put.
  case free
  /// The window grows or shrinks equally on both sides; its centre stays put.
  case symmetric
  /// The window keeps its width-to-height ratio; the opposite corner stays put.
  case aspectRatio
}

/// A shell command a gesture runs at one of its events.
public struct GestureCommand: Equatable, Sendable {
  /// The event that runs the command.
  public var phase: GestureEvent.Phase
  /// Run through `/bin/sh -c`. An empty command is kept (it is a row being
  /// edited in the settings window) but never run.
  public var command: String

  public init(on phase: GestureEvent.Phase, run command: String) {
    self.phase = phase
    self.command = command
  }
}

/// One gesture: hold `modifiers` and move the pointer to `operation` the window
/// under it. Several gestures may share an operation, with different options
/// or commands. A gesture has no name: among enabled gestures the keys are
/// unique, so the keys identify it.
///
/// What a gesture's options mean depends on its operation, and a native move
/// has none of its own: macOS fixes its keys and its press. Those rules are
/// kept on every change (`applyOperationRules`), not only when a gesture is
/// made, so a gesture is never in a state the rest of the app has to doubt.
public struct WindowGesture: Equatable, Sendable {
  /// What a gesture does to the window under the pointer: its kind. Spelled
  /// `operation` in preferences, notifications and commands.
  public enum Operation: String, Sendable, CaseIterable {
    /// Poltergeist moves the window while the keys are held. No click.
    case move
    /// Poltergeist resizes the window while the keys are held. No click.
    case resize
    /// macOS moves the window: its own "drag anywhere with ⌃⌘ and the pointer
    /// button" (`NSWindowShouldDragOnGesture`). Poltergeist only notices that
    /// such a drag began and ended, and announces it like any other gesture.
    /// Because there really is a press, window managers that look for
    /// one (AeroSpace) treat it as a genuine drag.
    case nativeMove
  }

  public var isEnabled: Bool
  public var operation: Operation { didSet { applyOperationRules() } }
  /// For a native move always `nativeDragKeys`.
  public var modifiers: ModifierSet { didSet { applyOperationRules() } }
  /// Resize only: drag the corner nearest the pointer instead of the bottom-right one.
  public var resizeFromNearestCorner: Bool
  /// Resize only.
  public var resizeMode: ResizeMode
  /// Move and resize only; a native move is a drag with a press by
  /// definition, and has `.none` here.
  public var press: Press { didSet { applyOperationRules() } }
  /// Move and resize only: bring the window to the front, and make it the
  /// focused one, when the gesture starts — as clicking it would. Tools that
  /// watch for a drag usually require this as well as a press, so it is on
  /// by default exactly when the gesture has one. Never for a native move:
  /// that is a real click on the window, which focuses it anyway.
  public var bringsToFront: Bool { didSet { applyOperationRules() } }
  /// Commands run at the gesture's events, in this order. Any number per
  /// event. Those for `begin` are waited for before the gesture starts
  /// tracking; those for `end` run whenever the begin ones ran.
  public var commands: [GestureCommand]

  public init(
    isEnabled: Bool = true,
    operation: Operation,
    modifiers: ModifierSet,
    resizeFromNearestCorner: Bool = false,
    resizeMode: ResizeMode = .free,
    press: Press = .none,
    bringsToFront: Bool? = nil,
    commands: [GestureCommand] = []
  ) {
    self.isEnabled = isEnabled
    self.operation = operation
    self.modifiers = modifiers
    self.resizeFromNearestCorner = resizeFromNearestCorner
    self.resizeMode = resizeMode
    self.press = press
    self.bringsToFront = bringsToFront ?? Self.bringsToFrontByDefault(press)
    self.commands = commands
    applyOperationRules()
  }

  /// A native move has the system's keys, whatever was asked for, and
  /// neither a press setting nor bringing to the front. Turning a gesture
  /// into one drops what it had; turning it back does not bring that back.
  private mutating func applyOperationRules() {
    guard operation == .nativeMove else { return }
    // Each only when it differs: an assignment here runs this again.
    if modifiers != Self.nativeDragKeys { modifiers = Self.nativeDragKeys }
    if press != .none { press = .none }
    if bringsToFront { bringsToFront = false }
  }

  /// Whether a gesture with this press setting brings its window to the
  /// front unless told otherwise.
  public static func bringsToFrontByDefault(_ press: Press) -> Bool {
    press != .none
  }

  /// The commands to run at `phase`, in order, skipping empty ones.
  public func commands(on phase: GestureEvent.Phase) -> [String] {
    commands.filter { $0.phase == phase && !$0.command.isEmpty }.map(\.command)
  }

  /// The keys as listeners and commands see them, e.g. `fn+control`.
  public var keys: String {
    modifiers.names.joined(separator: "+")
  }

  /// The keys macOS's own window dragging uses, with a press. Fixed
  /// by the system; a native-move gesture always has exactly these.
  public static let nativeDragKeys: ModifierSet = [.control, .command]

  /// Whether the gesture needs the user to press and hold, rather than being
  /// click-free.
  public var requiresPress: Bool {
    operation == .nativeMove || press == .held
  }

  /// Whether the gesture involves a press that Poltergeist must catch
  /// itself: the user's real one, or its own virtual one. (A native move's
  /// press is the opposite — it has to reach the window, for macOS to act on.)
  public var catchesPress: Bool {
    operation != .nativeMove && press != .none
  }

  /// Whether a click-free gesture sits on the keys macOS's own window
  /// dragging uses — so holding them triggers it before the click.
  public var usesNativeDragKeys: Bool {
    !requiresPress && modifiers == Self.nativeDragKeys
  }

  /// How logs refer to the gesture: "resize with fn+control+option".
  public var label: String {
    let keys = modifiers.isEmpty ? "no keys" : keys
    if requiresPress { return "\(operation.rawValue) with \(keys) and a press" }
    if press == .virtual {
      return "\(operation.rawValue) with \(keys) and a virtual press"
    }
    return "\(operation.rawValue) with \(keys)"
  }

  /// fn+control moves, fn+control+option resizes: the keys the Hummingbird
  /// app uses, where the idea of gestures without a press comes from.
  public static let defaults: [WindowGesture] = [
    WindowGesture(operation: .move, modifiers: [.fn, .control]),
    WindowGesture(operation: .resize, modifiers: [.fn, .control, .option]),
  ]
}

// MARK: - Preferences representation

extension WindowGesture {
  enum Field {
    static let enabled = "enabled"
    static let operation = "operation"
    static let modifiers = "modifiers"
    static let resizeFromNearestCorner = "resizeFromNearestCorner"
    static let resizeMode = "resizeMode"
    static let press = "press"
    static let bringToFront = "bringToFront"
    static let commands = "commands"
    static let commandPhase = "on"
    static let commandText = "run"
  }

  /// Parses one entry of the `gestures` preference. Returns `nil` when the
  /// operation or modifiers are missing, or any present field is invalid.
  public init?(preferenceValue: Any?) {
    guard
      let dictionary = preferenceValue as? [String: Any],
      let operationName = dictionary[Field.operation] as? String,
      let operation = Operation(preferenceName: operationName),
      // A native move has the system's keys, whatever the entry says.
      let modifiers = operation == .nativeMove
        ? Self.nativeDragKeys : ModifierSet(preferenceValue: dictionary[Field.modifiers]),
      let isEnabled = Self.bool(dictionary[Field.enabled], default: true),
      let nearestCorner = Self.bool(dictionary[Field.resizeFromNearestCorner], default: false),
      let resizeMode = Self.named(dictionary[Field.resizeMode], default: ResizeMode.free),
      let press = Self.named(dictionary[Field.press], default: Press.none),
      let bringsToFront = Self.bool(
        dictionary[Field.bringToFront], default: Self.bringsToFrontByDefault(press)),
      let commands = Self.commands(dictionary)
    else { return nil }
    self.init(
      isEnabled: isEnabled,
      operation: operation,
      modifiers: modifiers,
      resizeFromNearestCorner: nearestCorner,
      resizeMode: resizeMode,
      press: press,
      bringsToFront: bringsToFront,
      commands: commands
    )
  }

  /// The property-list form written to preferences. Values equal to their
  /// default are omitted.
  public var preferenceValue: [String: Any] {
    var dictionary: [String: Any] = [
      Field.operation: operation.rawValue,
      Field.modifiers: modifiers.names,
    ]
    if !isEnabled { dictionary[Field.enabled] = false }
    if resizeFromNearestCorner { dictionary[Field.resizeFromNearestCorner] = true }
    if resizeMode != .free { dictionary[Field.resizeMode] = resizeMode.rawValue }
    if press != .none { dictionary[Field.press] = press.rawValue }
    if bringsToFront != Self.bringsToFrontByDefault(press) {
      dictionary[Field.bringToFront] = bringsToFront
    }
    if !commands.isEmpty {
      dictionary[Field.commands] = commands.map {
        [Field.commandPhase: $0.phase.rawValue, Field.commandText: $0.command]
      }
    }
    return dictionary
  }

  /// The property-list form for an export: every field that applies to the
  /// operation written out, defaults included, so that a diff of two
  /// exports says exactly what changed; commands with nothing to run left
  /// out. Read back by `init(preferenceValue:)` as this gesture.
  public var exportValue: [String: Any] {
    var dictionary: [String: Any] = [
      Field.operation: operation.rawValue,
      Field.enabled: isEnabled,
      Field.commands: commands.filter { !$0.command.isEmpty }.map {
        [Field.commandPhase: $0.phase.rawValue, Field.commandText: $0.command]
      },
    ]
    // A native move has macOS's keys and press, and is not brought to the
    // front by Poltergeist: nothing of those to write.
    if operation != .nativeMove {
      dictionary[Field.modifiers] = modifiers.names
      dictionary[Field.press] = press.rawValue
      dictionary[Field.bringToFront] = bringsToFront
    }
    if operation == .resize {
      dictionary[Field.resizeFromNearestCorner] = resizeFromNearestCorner
      dictionary[Field.resizeMode] = resizeMode.rawValue
    }
    return dictionary
  }

  /// Parses the whole `gestures` preference.
  ///
  /// - A missing key yields the defaults.
  /// - A value that is not an array yields the defaults (and is reported as invalid).
  /// - Invalid entries are skipped and their indices reported, so one typo
  ///   does not take every other gesture down with it.
  public static func list(fromPreferenceValue value: Any?) -> (
    gestures: [WindowGesture], invalidIndices: [Int]
  ) {
    guard let value else { return (defaults, []) }
    guard let entries = value as? [Any] else { return (defaults, [0]) }
    var gestures: [WindowGesture] = []
    var invalid: [Int] = []
    for (index, entry) in entries.enumerated() {
      if let gesture = WindowGesture(preferenceValue: entry) {
        gestures.append(gesture)
      } else {
        invalid.append(index)
      }
    }
    return (gestures, invalid)
  }

  /// What the settings window writes for `gestures`: those, then every entry
  /// of `stored` (the preference value now) that `list` could not read, as
  /// it was. An edit in the window must not delete what the user wrote with
  /// `defaults write` and has yet to correct. A stored value that is not a
  /// list at all was not read, whatever it holds — `list` shows the defaults
  /// instead — so it is kept whole, as one entry.
  ///
  /// With `inFull`, each gesture in its export form (`exportValue`).
  public static func preferenceValue(
    of gestures: [WindowGesture], keepingUnreadIn stored: Any?, inFull: Bool = false
  ) -> [Any] {
    let unread: [Any] =
      switch stored {
      case nil: []
      case let list as [Any]: list.filter { WindowGesture(preferenceValue: $0) == nil }
      case let other?: [other]
      }
    return gestures.map { inFull ? $0.exportValue : $0.preferenceValue } + unread
  }

  /// For every enabled gesture that shares its keys with other enabled
  /// gestures: the indices of those others. Symmetric — each member of a
  /// clash lists all the rest — so it can be reported the same way on every
  /// row involved, wherever they sit in the list.
  public static func conflicts(in gestures: [WindowGesture]) -> [Int: [Int]] {
    var groups: [Trigger: [Int]] = [:]
    for (index, gesture) in gestures.enumerated()
    where gesture.isEnabled && !gesture.modifiers.isEmpty {
      groups[gesture.trigger, default: []].append(index)
    }
    var conflicts: [Int: [Int]] = [:]
    for indices in groups.values where indices.count > 1 {
      for index in indices {
        conflicts[index] = indices.filter { $0 != index }
      }
    }
    return conflicts
  }

  /// The gesture that a press with these keys held would start, if it is one
  /// whose press Poltergeist must catch. (A native move's press has to reach
  /// the window instead.)
  public static func catchingPress(with held: ModifierSet, in gestures: [WindowGesture])
    -> WindowGesture?
  {
    guard !held.isEmpty,
      let first = gestures.first(where: {
        $0.isEnabled && $0.requiresPress && $0.modifiers == held
      }), first.catchesPress
    else { return nil }
    return first
  }

  /// What sets a gesture off. Two gestures clash only if both parts match:
  /// the same keys with and without a press are different triggers.
  struct Trigger: Hashable {
    let modifiers: ModifierSet
    let requiresPress: Bool
  }

  var trigger: Trigger {
    Trigger(modifiers: modifiers, requiresPress: requiresPress)
  }

  /// Booleans arrive as real booleans from the settings window, but as the
  /// strings `1`/`0`/`true`/... from `defaults write ... '{enabled=0;}'`,
  /// because old-style property lists only have strings.
  static func bool(_ value: Any?, default defaultValue: Bool) -> Bool? {
    switch value {
    case nil: return defaultValue
    case let bool as Bool: return bool
    case let string as String:
      switch string.lowercased() {
      case "1", "true", "yes": return true
      case "0", "false", "no": return false
      default: return nil
      }
    default: return nil
    }
  }

  /// Parses `commands = ({on=begin; run="...";}, ...)`. `nil` if any entry is
  /// malformed.
  static func commands(_ dictionary: [String: Any]) -> [GestureCommand]? {
    var commands: [GestureCommand] = []
    guard let value = dictionary[Field.commands] else { return commands }
    guard let entries = value as? [[String: Any]] else { return nil }
    for entry in entries {
      guard
        let phaseName = entry[Field.commandPhase] as? String,
        let phase = GestureEvent.Phase(preferenceName: phaseName),
        let command = entry[Field.commandText] as? String
      else { return nil }
      commands.append(GestureCommand(on: phase, run: command))
    }
    return commands
  }

  /// A named option: its default when absent, `nil` when present but unknown.
  static func named<Option: RawRepresentable & CaseIterable>(
    _ value: Any?, default defaultValue: Option
  ) -> Option? where Option.RawValue == String {
    guard let value else { return defaultValue }
    guard let name = value as? String else { return nil }
    return Option(preferenceName: name)
  }
}

extension WindowGesture {
  /// The gestures as they can run. Where a virtual press cannot arrive
  /// (`PermissionGrant.virtualPressArrives`), a gesture with one runs
  /// without it, as a click-free gesture does: the window still moves and
  /// resizes, only window managers do not see a drag. Waiting for a press
  /// that never comes, it did nothing at all.
  public static func runnable(
    _ gestures: [WindowGesture], virtualPressArrives: Bool
  ) -> [WindowGesture] {
    guard !virtualPressArrives else { return gestures }
    return gestures.map { gesture in
      guard gesture.press == .virtual else { return gesture }
      var runnable = gesture
      runnable.press = .none
      return runnable
    }
  }
}
