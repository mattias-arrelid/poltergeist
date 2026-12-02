/// The modifier keys that can make up a gesture.
///
/// Stored in preferences as an array of names (`fn control option`), so the
/// raw values here are private to the process and never persisted.
public struct ModifierSet: OptionSet, Hashable, Sendable {
  public let rawValue: UInt8

  public init(rawValue: UInt8) {
    self.rawValue = rawValue
  }

  public static let fn = ModifierSet(rawValue: 1 << 0)
  public static let control = ModifierSet(rawValue: 1 << 1)
  public static let option = ModifierSet(rawValue: 1 << 2)
  public static let command = ModifierSet(rawValue: 1 << 3)
  public static let shift = ModifierSet(rawValue: 1 << 4)

  /// Every modifier, in the order they are listed in the UI and written to preferences.
  public static let ordered: [(modifier: ModifierSet, name: String)] = [
    (.fn, "fn"),
    (.control, "control"),
    (.option, "option"),
    (.command, "command"),
    (.shift, "shift"),
  ]

  private static let aliases: [String: ModifierSet] = [
    "fn": .fn, "function": .fn, "globe": .fn,
    "control": .control, "ctrl": .control,
    "option": .option, "opt": .option, "alt": .option,
    "command": .command, "cmd": .command,
    "shift": .shift,
  ]

  /// Canonical names, e.g. `["fn", "control", "option"]`.
  public var names: [String] {
    Self.ordered.filter { contains($0.modifier) }.map(\.name)
  }

  /// Parses modifier names, case-insensitively and with common aliases.
  /// Returns `nil` if any name is unknown, so a typo never silently
  /// produces a different (possibly much easier to trigger) combination.
  public init?(names: [String]) {
    var result: ModifierSet = []
    for name in names {
      guard let modifier = Self.aliases[name.lowercased()] else { return nil }
      result.insert(modifier)
    }
    self = result
  }

  /// Parses a single string such as `"fn+ctrl+opt"`, `"fn control option"` or `"fn,ctrl"`.
  public init?(string: String) {
    let parts = string.split(whereSeparator: { " +,".contains($0) }).map(String.init)
    self.init(names: parts)
  }

  /// Parses a value read from preferences: an array of names or a single string.
  public init?(preferenceValue: Any?) {
    switch preferenceValue {
    case let names as [String]:
      self.init(names: names)
    case let string as String:
      self.init(string: string)
    default:
      return nil
    }
  }
}
