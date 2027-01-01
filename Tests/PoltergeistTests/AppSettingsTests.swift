import Foundation
import PoltergeistCore
import Testing

@testable import Poltergeist

/// `AppSettings` against a preferences domain of its own, emptied before and
/// after each test. One domain for all, so one test at a time: macOS keeps an
/// empty file for every domain there has been.
@MainActor
@Suite(.serialized) struct AppSettingsTests {
  private let suiteName = "com.arrelid.poltergeist.tests"

  /// Runs `body` with an empty preferences domain.
  private func withDefaults(_ body: @MainActor (UserDefaults) async throws -> Void) async throws {
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defaults.removePersistentDomain(forName: suiteName)
    defer { defaults.removePersistentDomain(forName: suiteName) }
    try await body(defaults)
  }

  /// A change made behind the settings' back is taken in a moment later, on
  /// the main actor; wait for it.
  private func eventually(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while !condition(), ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(condition())
  }

  private var stored: (UserDefaults) -> Any? {
    { $0.persistentDomain(forName: suiteName)?[PreferenceKey.gestures.rawValue] }
  }

  @Test func anEmptyDomainGivesTheDefaults() async throws {
    try await withDefaults { defaults in
      let settings = AppSettings(defaults: defaults)
      #expect(settings.enabled)
      #expect(settings.showMenuBarIcon)
      #expect(!settings.showInDock)
      #expect(settings.gestures == WindowGesture.defaults)
      #expect(settings.invalidGestureCount == 0)
    }
  }

  @Test func readingWritesNothing() async throws {
    try await withDefaults { defaults in
      _ = AppSettings(defaults: defaults)
      // Nil where there never was one, empty where another test's was removed.
      #expect(defaults.persistentDomain(forName: suiteName)?.isEmpty ?? true)
    }
  }

  @Test func aChangeMadeInTheWindowIsWritten() async throws {
    try await withDefaults { defaults in
      let settings = AppSettings(defaults: defaults)
      settings.enabled = false
      settings.rows = [
        GestureRow(
          gesture: WindowGesture(
            operation: .resize, modifiers: [.fn, .shift], resizeMode: .aspectRatio))
      ]
      #expect(defaults.object(forKey: PreferenceKey.enabled.rawValue) as? Bool == false)
      let entry = try #require((stored(defaults) as? [[String: Any]])?.first)
      #expect(entry["operation"] as? String == "resize")
      #expect(entry["modifiers"] as? [String] == ["fn", "shift"])
      #expect(entry["resizeMode"] as? String == "aspectRatio")
    }
  }

  @Test func aChangeMadeElsewhereIsPickedUp() async throws {
    try await withDefaults { defaults in
      let settings = AppSettings(defaults: defaults)
      defaults.set(false, forKey: PreferenceKey.enabled.rawValue)
      defaults.set(
        [["operation": "move", "modifiers": "cmd+shift"]], forKey: PreferenceKey.gestures.rawValue)
      try await eventually { settings.gestures.count == 1 && !settings.enabled }
      #expect(
        settings.gestures == [WindowGesture(operation: .move, modifiers: [.command, .shift])])
    }
  }

  /// What the user wrote with `defaults write` stays as they wrote it: taking
  /// it in must not replace it with our own spelling of the same thing.
  @Test func whatWasReadIsNotWrittenBack() async throws {
    try await withDefaults { defaults in
      let settings = AppSettings(defaults: defaults)
      let written: [[String: String]] = [
        ["operation": "MOVE", "modifiers": "ctrl+opt", "enabled": "yes"],
        ["operation": "no such thing"],
      ]
      defaults.set(written, forKey: PreferenceKey.gestures.rawValue)
      try await eventually { settings.invalidGestureCount == 1 }
      #expect(
        settings.gestures == [WindowGesture(operation: .move, modifiers: [.control, .option])])
      #expect(stored(defaults) as? [[String: String]] == written)
    }
  }

  /// An entry with a typo is not shown, but an edit in the window must not
  /// delete it: it is there to be corrected.
  @Test func anEditInTheWindowKeepsWhatCouldNotBeRead() async throws {
    try await withDefaults { defaults in
      let settings = AppSettings(defaults: defaults)
      defaults.set(
        [["operation": "move", "modifiers": "fn"], ["operation": "no such thing"]],
        forKey: PreferenceKey.gestures.rawValue)
      try await eventually { settings.invalidGestureCount == 1 }
      settings.rows = [GestureRow(gesture: WindowGesture(operation: .resize, modifiers: [.fn]))]
      let entries = try #require(stored(defaults) as? [[String: Any]])
      #expect(entries.map { $0["operation"] as? String } == ["resize", "no such thing"])
      try await eventually { settings.invalidGestureCount == 1 }
    }
  }

  /// What the settings window knows about a row has to stay with its
  /// gesture when the list is rewritten behind its back.
  @Test func aChangeMadeElsewhereKeepsTheRowsItDoesNotTouch() async throws {
    try await withDefaults { defaults in
      let settings = AppSettings(defaults: defaults)
      let resize = try #require(settings.rows.last)
      defaults.set([resize.gesture.preferenceValue], forKey: PreferenceKey.gestures.rawValue)
      try await eventually { settings.rows.count == 1 }
      #expect(settings.rows.first?.id == resize.id)
    }
  }

  @Test func restoringTheDefaultsRemovesTheKey() async throws {
    try await withDefaults { defaults in
      let settings = AppSettings(defaults: defaults)
      settings.rows = []
      #expect(stored(defaults) != nil)
      settings.resetGestures()
      #expect(settings.gestures == WindowGesture.defaults)
      #expect(stored(defaults) == nil)
    }
  }

  /// What `--export-settings` writes: the documented keys, and nothing
  /// else; given back to a domain, it is the same settings. An entry that
  /// could not be read goes with them, as it was.
  @Test func anExportImportedElsewhereIsTheSameSettings() async throws {
    try await withDefaults { defaults in
      defaults.set(false, forKey: PreferenceKey.enabled.rawValue)
      defaults.set(true, forKey: PreferenceKey.showInDock.rawValue)
      defaults.set("unrelated", forKey: "NSWindow Frame Settings")
      let unreadable: [String: Any] = ["operation": "teleport"]
      defaults.set(
        [
          WindowGesture(operation: .resize, modifiers: [.fn], press: .virtual).preferenceValue,
          unreadable,
        ],
        forKey: PreferenceKey.gestures.rawValue)
      let exported = AppSettings(defaults: defaults).exported()
      #expect(Set(exported.keys) == Set(PreferenceKey.allCases.map(\.rawValue)))
      // Through the file format, as `defaults import` would see it.
      let data = try PropertyListSerialization.data(
        fromPropertyList: exported, format: .xml, options: 0)
      let read = try #require(
        try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])

      let otherName = "\(suiteName).imported"
      let other = try #require(UserDefaults(suiteName: otherName))
      defer { other.removePersistentDomain(forName: otherName) }
      other.setPersistentDomain(read, forName: otherName)
      let original = AppSettings(defaults: defaults)
      let imported = AppSettings(defaults: other)
      #expect(imported.enabled == original.enabled)
      #expect(imported.showInDock == original.showInDock)
      #expect(imported.showMenuBarIcon == original.showMenuBarIcon)
      #expect(imported.gestures == original.gestures)
      #expect(imported.invalidGestureCount == 1)
    }
  }
}
