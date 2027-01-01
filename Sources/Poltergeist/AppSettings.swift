import Foundation
import Observation
import PoltergeistCore

/// The app's preferences, backed by `UserDefaults.standard` (the
/// `com.arrelid.poltergeist` domain when running from the app bundle).
///
/// Changes flow both ways: the settings window writes through the properties
/// here, and `defaults write com.arrelid.poltergeist ...` from a terminal is picked
/// up live through key-value observing.
@MainActor
@Observable
final class AppSettings {
  var enabled: Bool { didSet { write(.enabled, enabled, changed: enabled != oldValue) } }
  var showMenuBarIcon: Bool {
    didSet { write(.showMenuBarIcon, showMenuBarIcon, changed: showMenuBarIcon != oldValue) }
  }
  var showInDock: Bool {
    didSet { write(.showInDock, showInDock, changed: showInDock != oldValue) }
  }
  /// The gestures, each with an identity for the settings window. This is
  /// what the window edits; `gestures` follows.
  var rows: [GestureRow] {
    didSet {
      let new = rows.map(\.gesture)
      guard new != gestures else { return }
      gestures = new
      guard !isReloading else { return }
      let key = PreferenceKey.gestures.rawValue
      defaults.set(
        WindowGesture.preferenceValue(of: new, keepingUnreadIn: defaults.object(forKey: key)),
        forKey: key)
    }
  }
  /// The gestures of `rows`, in order. Kept rather than computed: the
  /// gesture controller reads it for every pointer event.
  private(set) var gestures: [WindowGesture]
  /// Number of `gestures` entries in preferences that could not be parsed.
  private(set) var invalidGestureCount = 0

  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private var isReloading = false
  @ObservationIgnored private var observer: DefaultsObserver?

  /// Settings that are not the account's, as Poltergeist comes, and gone
  /// afterwards: for rendering what the account's may not show.
  static func withScratch(_ use: (AppSettings) -> Void) {
    // One name for all: macOS keeps an empty file for each, emptied or not.
    let suite = "com.arrelid.poltergeist.scratch"
    guard let defaults = UserDefaults(suiteName: suite) else { return }
    // Before too: a render that was cut short leaves its own.
    defaults.removePersistentDomain(forName: suite)
    use(AppSettings(defaults: defaults))
    defaults.removePersistentDomain(forName: suite)
  }

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    defaults.register(defaults: [
      PreferenceKey.enabled.rawValue: true,
      PreferenceKey.showMenuBarIcon.rawValue: true,
      PreferenceKey.showInDock.rawValue: false,
    ])
    enabled = defaults.bool(forKey: PreferenceKey.enabled.rawValue)
    showMenuBarIcon = defaults.bool(forKey: PreferenceKey.showMenuBarIcon.rawValue)
    showInDock = defaults.bool(forKey: PreferenceKey.showInDock.rawValue)
    let parsed = Self.readGestures(defaults)
    gestures = parsed.gestures
    rows = GestureRow.rows(for: parsed.gestures, keeping: [])
    invalidGestureCount = parsed.invalidIndices.count

    let keys = PreferenceKey.allCases.map(\.rawValue)
    observer = DefaultsObserver(defaults: defaults, keys: keys) { [weak self] in
      Task { @MainActor in self?.reload() }
    }
  }

  /// The documented preferences (`PreferenceKey`), every option written
  /// out, for a file to keep with one's dotfiles and give back to
  /// `defaults import`. A gesture entry that cannot be read is kept as it is,
  /// as the settings window keeps it.
  func exported() -> [String: Any] {
    let stored = defaults.object(forKey: PreferenceKey.gestures.rawValue)
    return [
      PreferenceKey.enabled.rawValue: enabled,
      PreferenceKey.showMenuBarIcon.rawValue: showMenuBarIcon,
      PreferenceKey.showInDock.rawValue: showInDock,
      PreferenceKey.gestures.rawValue: WindowGesture.preferenceValue(
        of: gestures, keepingUnreadIn: stored, inFull: true),
    ]
  }

  func resetGestures() {
    defaults.removeObject(forKey: PreferenceKey.gestures.rawValue)
    reload()
  }

  private static func readGestures(_ defaults: UserDefaults) -> (
    gestures: [WindowGesture], invalidIndices: [Int]
  ) {
    WindowGesture.list(
      fromPreferenceValue: defaults.object(forKey: PreferenceKey.gestures.rawValue))
  }

  /// Re-reads everything from preferences. Assigns only what actually changed,
  /// so the settings window does not lose focus while the user is typing.
  ///
  /// Also called for this process's own writes, which change nothing here:
  /// only a change is logged.
  private func reload() {
    isReloading = true
    defer { isReloading = false }
    var changed: [PreferenceKey] = []
    func take<Value: Equatable>(
      _ value: Value, into property: ReferenceWritableKeyPath<AppSettings, Value>,
      _ key: PreferenceKey
    ) {
      guard self[keyPath: property] != value else { return }
      self[keyPath: property] = value
      changed.append(key)
    }
    take(defaults.bool(forKey: PreferenceKey.enabled.rawValue), into: \.enabled, .enabled)
    take(
      defaults.bool(forKey: PreferenceKey.showMenuBarIcon.rawValue), into: \.showMenuBarIcon,
      .showMenuBarIcon)
    take(defaults.bool(forKey: PreferenceKey.showInDock.rawValue), into: \.showInDock, .showInDock)
    let parsed = Self.readGestures(defaults)
    // The rows keep their identities, so what the window knows about each
    // (selected, being typed in) stays with it.
    if parsed.gestures != gestures {
      rows = GestureRow.rows(for: parsed.gestures, keeping: rows)
      changed.append(.gestures)
    }
    if parsed.invalidIndices.count != invalidGestureCount {
      invalidGestureCount = parsed.invalidIndices.count
    }
    if !changed.isEmpty {
      trace("preferences changed: \(changed.map(\.rawValue).joined(separator: ", "))")
    }
  }

  private func write(_ key: PreferenceKey, _ value: Any, changed: Bool) {
    // Values that came *from* preferences are not written back: that would
    // replace what the user typed into `defaults write` with our
    // normalised form (and drop entries we could not parse).
    guard changed, !isReloading else { return }
    defaults.set(value, forKey: key.rawValue)
  }
}

/// Key-value observes `UserDefaults`, which (unlike `didChangeNotification`)
/// also fires for changes made by other processes such as `defaults write`.
///
/// `UserDefaults` is documented as thread-safe but not annotated `Sendable`.
private final class DefaultsObserver: NSObject, @unchecked Sendable {
  private let defaults: UserDefaults
  private let keys: [String]
  private let onChange: @Sendable () -> Void

  init(defaults: UserDefaults, keys: [String], onChange: @escaping @Sendable () -> Void) {
    self.defaults = defaults
    self.keys = keys
    self.onChange = onChange
    super.init()
    for key in keys {
      defaults.addObserver(self, forKeyPath: key, options: [], context: nil)
    }
  }

  deinit {
    for key in keys {
      defaults.removeObserver(self, forKeyPath: key)
    }
  }

  // Called on an arbitrary thread for cross-process changes.
  override func observeValue(
    forKeyPath keyPath: String?,
    of object: Any?,
    change: [NSKeyValueChangeKey: Any]?,
    context: UnsafeMutableRawPointer?
  ) {
    onChange()
  }
}
