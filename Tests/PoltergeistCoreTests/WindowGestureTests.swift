import CoreGraphics
import Testing

@testable import PoltergeistCore

@Suite struct WindowGestureTests {
  @Test func defaultsAreAMoveAndAResize() {
    #expect(WindowGesture.defaults.map(\.operation) == [.move, .resize])
    #expect(WindowGesture.defaults[0].modifiers == [.fn, .control])
    #expect(WindowGesture.defaults[1].modifiers == [.fn, .control, .option])
  }

  @Test func roundTripsThroughPreferences() {
    let gesture = WindowGesture(
      operation: .move, modifiers: [.fn, .shift],
      commands: [
        GestureCommand(on: .begin, run: "aerospace layout floating"),
        GestureCommand(on: .end, run: "true"),
      ])
    #expect(WindowGesture(preferenceValue: gesture.preferenceValue) == gesture)
  }

  @Test func omitsEmptyCommands() {
    let value = WindowGesture(operation: .move, modifiers: [.fn]).preferenceValue
    #expect(value["commands"] == nil)
    #expect(value["modifiers"] as? [String] == ["fn"])
  }

  @Test func parsesLenientInput() {
    // What `defaults write ... -array '{operation=Resize;modifiers="ctrl+opt";}'` produces.
    let value: [String: Any] = ["operation": "Resize", "modifiers": "ctrl+opt"]
    #expect(
      WindowGesture(preferenceValue: value)
        == WindowGesture(operation: .resize, modifiers: [.control, .option]))
  }

  @Test func rejectsInvalidEntries() {
    #expect(WindowGesture(preferenceValue: ["operation": "fly", "modifiers": ["fn"]]) == nil)
    #expect(WindowGesture(preferenceValue: ["operation": "move", "modifiers": ["hyper"]]) == nil)
    #expect(WindowGesture(preferenceValue: ["operation": "move"]) == nil)
    #expect(WindowGesture(preferenceValue: "move") == nil)
  }

  @Test func listFallsBackToDefaultsWhenUnset() {
    let result = WindowGesture.list(fromPreferenceValue: nil)
    #expect(result.gestures == WindowGesture.defaults)
    #expect(result.invalidIndices.isEmpty)
  }

  @Test func emptyListMeansNoGestures() {
    let result = WindowGesture.list(fromPreferenceValue: [Any]())
    #expect(result.gestures.isEmpty)
    #expect(result.invalidIndices.isEmpty)
  }

  @Test func listSkipsAndReportsInvalidEntries() {
    let value: [Any] = [
      ["operation": "move", "modifiers": ["fn"]],
      ["operation": "nope", "modifiers": ["fn"]],
      ["name": "r", "operation": "resize", "modifiers": ["cmd", "shift"]],
    ]
    let result = WindowGesture.list(fromPreferenceValue: value)
    #expect(result.gestures.map(\.operation) == [.move, .resize])
    #expect(result.invalidIndices == [1])
  }

  @Test func writingKeepsTheEntriesThatCouldNotBeRead() {
    let stored: [Any] = [
      ["operation": "move", "modifiers": ["fn"]],
      ["operation": "nope", "modifiers": ["fn"]],
    ]
    let edited = [WindowGesture(operation: .resize, modifiers: [.fn])]
    let value = WindowGesture.preferenceValue(of: edited, keepingUnreadIn: stored)
    #expect(WindowGesture.list(fromPreferenceValue: value).gestures == edited)
    #expect(value.count == 2)
    #expect((value[1] as? [String: Any])?["operation"] as? String == "nope")
  }

  @Test func writingKeepsAStoredValueThatIsNoList() {
    let edited = [WindowGesture(operation: .move, modifiers: [.fn])]
    let value = WindowGesture.preferenceValue(of: edited, keepingUnreadIn: "oops")
    #expect(value.count == 2)
    #expect(value[1] as? String == "oops")
    let read = WindowGesture.list(fromPreferenceValue: value)
    #expect(read.gestures == edited)
    #expect(read.invalidIndices == [1])
  }

  /// A single gesture written without `-array` is read as no list at all
  /// (the defaults are shown), so the first edit must not drop it for being
  /// a valid gesture. Kept as an entry, it is read from then on.
  @Test func writingKeepsAGestureThatWasStoredWithoutAList() {
    let stored: [String: Any] = ["operation": "resize", "modifiers": ["fn", "shift"]]
    #expect(WindowGesture.list(fromPreferenceValue: stored).invalidIndices == [0])
    let edited = [WindowGesture(operation: .move, modifiers: [.fn])]
    let value = WindowGesture.preferenceValue(of: edited, keepingUnreadIn: stored)
    #expect(value.count == 2)
    let read = WindowGesture.list(fromPreferenceValue: value)
    #expect(
      read.gestures == edited + [WindowGesture(operation: .resize, modifiers: [.fn, .shift])])
    #expect(read.invalidIndices.isEmpty)
  }

  @Test func writingWithNothingStoredWritesTheGestures() {
    let edited = [WindowGesture(operation: .move, modifiers: [.fn])]
    let value = WindowGesture.preferenceValue(of: edited, keepingUnreadIn: nil)
    #expect(value.count == 1)
  }

  @Test func nonArrayValueFallsBackToDefaults() {
    let result = WindowGesture.list(fromPreferenceValue: "oops")
    #expect(result.gestures == WindowGesture.defaults)
    #expect(!result.invalidIndices.isEmpty)
  }
}

@Suite struct GestureOptionTests {
  @Test func gesturesAreIdentifiedByTheirKeys() {
    let gesture = WindowGesture(operation: .resize, modifiers: [.option, .fn])
    #expect(gesture.keys == "fn+option")
    #expect(gesture.label == "resize with fn+option")
    #expect(WindowGesture(operation: .move, modifiers: []).label == "move with no keys")
  }

  @Test func recognisesTheNativeDragKeys() {
    #expect(WindowGesture(operation: .move, modifiers: [.control, .command]).usesNativeDragKeys)
    #expect(WindowGesture(operation: .resize, modifiers: [.command, .control]).usesNativeDragKeys)
    #expect(
      !WindowGesture(operation: .move, modifiers: [.control, .command, .shift]).usesNativeDragKeys)
    #expect(!WindowGesture(operation: .move, modifiers: [.control]).usesNativeDragKeys)
  }

  @Test func disabledGesturesNeverFire() {
    let disabled = WindowGesture(isEnabled: false, operation: .move, modifiers: [.fn])
    let fallback = WindowGesture(operation: .resize, modifiers: [.fn])
    var tracker = GestureTracker()
    #expect(tracker.handle(held: [.fn], gestures: [disabled], enabled: true) == [])
    // A disabled gesture does not shadow a later one with the same keys.
    #expect(
      tracker.handle(held: [.fn], gestures: [disabled, fallback], enabled: true) == [
        .begin(fallback)
      ])
  }

  @Test func disablingTheActiveGestureEndsItsGesture() {
    var gesture = WindowGesture(operation: .move, modifiers: [.fn])
    var tracker = GestureTracker()
    _ = tracker.handle(held: [.fn], gestures: [gesture], enabled: true)
    gesture.isEnabled = false
    #expect(tracker.handle(held: [.fn], gestures: [gesture], enabled: true) == [.end])
  }

  @Test func optionsRoundTripThroughPreferences() {
    let gesture = WindowGesture(
      isEnabled: false, operation: .resize, modifiers: [.command],
      resizeFromNearestCorner: true, resizeMode: .aspectRatio,
      commands: [GestureCommand(on: .begin, run: "a"), GestureCommand(on: .end, run: "b")])
    #expect(WindowGesture(preferenceValue: gesture.preferenceValue) == gesture)
  }

  @Test func defaultOptionsAreOmittedFromPreferences() {
    let value = WindowGesture(operation: .move, modifiers: [.fn]).preferenceValue
    #expect(Set(value.keys) == ["operation", "modifiers"])
    let resize = WindowGesture(operation: .resize, modifiers: [.fn]).preferenceValue
    #expect(Set(resize.keys) == ["operation", "modifiers"])
  }

  @Test func parsesStringBooleansFromDefaultsWrite() {
    // `defaults write ... '{operation=resize; modifiers=fn; enabled=0; resizeFromNearestCorner=YES;}'`
    let value: [String: Any] = [
      "operation": "resize", "modifiers": "fn", "enabled": "0", "resizeFromNearestCorner": "YES",
      "resizeMode": "symmetric",
    ]
    let gesture = WindowGesture(preferenceValue: value)
    #expect(gesture?.isEnabled == false)
    #expect(gesture?.resizeFromNearestCorner == true)
    #expect(gesture?.resizeMode == .symmetric)
  }

  @Test func rejectsInvalidOptions() {
    #expect(
      WindowGesture(preferenceValue: ["operation": "move", "modifiers": "fn", "enabled": "maybe"])
        == nil)
    #expect(
      WindowGesture(preferenceValue: [
        "operation": "resize", "modifiers": "fn", "resizeMode": "wobbly",
      ])
        == nil)
  }
}

@Suite struct GestureCommandTests {
  func gesture(_ fields: [String: Any]) -> WindowGesture? {
    var value: [String: Any] = ["operation": "move", "modifiers": "fn"]
    value.merge(fields) { _, new in new }
    return WindowGesture(preferenceValue: value)
  }

  @Test func anyNumberOfCommandsPerEventInOrder() {
    let parsed = gesture([
      "commands": [
        ["on": "begin", "run": "one"], ["on": "end", "run": "two"],
        ["on": "begin", "run": "three"], ["on": "End", "run": "four"],
      ]
    ])
    #expect(parsed?.commands(on: .begin) == ["one", "three"])
    #expect(parsed?.commands(on: .end) == ["two", "four"])
  }

  @Test func emptyCommandsAreKeptButNeverRun() {
    // A row being edited in the settings window: it must survive a round
    // trip through preferences, or it would vanish while being typed into.
    let parsed = gesture(["commands": [["on": "begin", "run": ""]]])
    #expect(parsed?.commands == [GestureCommand(on: .begin, run: "")])
    #expect(parsed?.commands(on: .begin) == [])
    #expect(parsed.flatMap { WindowGesture(preferenceValue: $0.preferenceValue) } == parsed)
  }

  @Test func malformedCommandsInvalidateTheGesture() {
    #expect(gesture(["commands": [["on": "midway", "run": "x"]]]) == nil)
    #expect(gesture(["commands": [["on": "begin"]]]) == nil)
    #expect(gesture(["commands": "echo hi"]) == nil)
  }

  @Test func noCommandsByDefault() {
    #expect(gesture([:])?.commands == [])
  }
}

@Suite struct GestureConflictTests {
  let a = WindowGesture(operation: .move, modifiers: [.fn])
  let b = WindowGesture(operation: .resize, modifiers: [.fn])
  let c = WindowGesture(operation: .move, modifiers: [.command])

  @Test func clashesAreReportedOnEveryGestureInvolved() {
    #expect(WindowGesture.conflicts(in: [a, c, b]) == [0: [2], 2: [0]])
  }

  @Test func theResultDoesNotDependOnOrder() {
    #expect(WindowGesture.conflicts(in: [b, c, a]) == [0: [2], 2: [0]])
  }

  @Test func threeWayClashListsAllTheOthers() {
    #expect(WindowGesture.conflicts(in: [a, b, a]) == [0: [1, 2], 1: [0, 2], 2: [0, 1]])
  }

  @Test func disabledAndKeylessGesturesDoNotClash() {
    var disabled = b
    disabled.isEnabled = false
    let keyless = WindowGesture(operation: .move, modifiers: [])
    #expect(WindowGesture.conflicts(in: [a, disabled, keyless, keyless]).isEmpty)
  }

  @Test func distinctKeysDoNotClash() {
    #expect(WindowGesture.conflicts(in: [a, c]).isEmpty)
  }
}

@Suite struct BringToFrontTests {
  let keys: ModifierSet = [.fn, .control]

  @Test func followsThePressSettingByDefault() {
    #expect(!WindowGesture(operation: .move, modifiers: keys).bringsToFront)
    #expect(WindowGesture(operation: .move, modifiers: keys, press: .held).bringsToFront)
    #expect(WindowGesture(operation: .resize, modifiers: keys, press: .virtual).bringsToFront)
  }

  @Test func canBeSetApartFromThePress() {
    #expect(
      !WindowGesture(operation: .move, modifiers: keys, press: .virtual, bringsToFront: false)
        .bringsToFront)
    #expect(WindowGesture(operation: .move, modifiers: keys, bringsToFront: true).bringsToFront)
  }

  @Test func neverForANativeMove() {
    // The real click on the window focuses it already.
    let native = WindowGesture(
      operation: .nativeMove, modifiers: WindowGesture.nativeDragKeys, bringsToFront: true)
    #expect(!native.bringsToFront)
  }

  @Test func onlyWrittenWhenItDiffersFromTheDefault() {
    #expect(
      WindowGesture(operation: .move, modifiers: keys, press: .virtual).preferenceValue[
        "bringToFront"]
        == nil)
    #expect(WindowGesture(operation: .move, modifiers: keys).preferenceValue["bringToFront"] == nil)
    let off = WindowGesture(
      operation: .move, modifiers: keys, press: .virtual, bringsToFront: false)
    #expect(off.preferenceValue["bringToFront"] as? Bool == false)
    #expect(WindowGesture(preferenceValue: off.preferenceValue) == off)
    let on = WindowGesture(operation: .resize, modifiers: keys, bringsToFront: true)
    #expect(on.preferenceValue["bringToFront"] as? Bool == true)
    #expect(WindowGesture(preferenceValue: on.preferenceValue) == on)
  }

  @Test func parsedDefaultFollowsTheParsedPress() {
    let virtual = WindowGesture(preferenceValue: [
      "operation": "move", "modifiers": "fn", "press": "virtual",
    ])
    #expect(virtual?.bringsToFront == true)
    let plain = WindowGesture(preferenceValue: ["operation": "move", "modifiers": "fn"])
    #expect(plain?.bringsToFront == false)
    let explicit = WindowGesture(
      preferenceValue: [
        "operation": "move", "modifiers": "fn", "press": "virtual", "bringToFront": "no",
      ])
    #expect(explicit?.bringsToFront == false)
  }

  // MARK: Export

  /// Every kind of gesture comes back from its export as it was.
  @Test func anExportReadsBackAsTheSameGesture() {
    var withCommands = WindowGesture(operation: .move, modifiers: [.fn, .shift], press: .held)
    withCommands.commands = [
      GestureCommand(on: .begin, run: "echo \"$POLTERGEIST_WINDOW_ID\""),
      GestureCommand(on: .end, run: "true"),
    ]
    var off = WindowGesture(operation: .move, modifiers: [.option])
    off.isEnabled = false
    off.bringsToFront = true
    let gestures = [
      withCommands, off,
      WindowGesture(operation: .nativeMove, modifiers: []),
      WindowGesture(
        operation: .resize, modifiers: [.control, .command], resizeFromNearestCorner: true,
        resizeMode: .aspectRatio, press: .virtual),
    ]
    for gesture in gestures {
      #expect(WindowGesture(preferenceValue: gesture.exportValue) == gesture, "\(gesture.label)")
    }
  }

  /// Defaults included, so that a diff of two exports says what changed;
  /// only what applies to the operation.
  @Test func anExportWritesEveryOptionThatApplies() {
    let move = WindowGesture(operation: .move, modifiers: [.fn]).exportValue
    #expect(
      Set(move.keys) == ["operation", "enabled", "commands", "modifiers", "press", "bringToFront"])
    let resize = WindowGesture(operation: .resize, modifiers: [.fn]).exportValue
    #expect(resize["resizeMode"] as? String == "free")
    #expect(resize["resizeFromNearestCorner"] as? Bool == false)
    let native = WindowGesture(operation: .nativeMove, modifiers: []).exportValue
    #expect(Set(native.keys) == ["operation", "enabled", "commands"])
  }

  @Test func anExportLeavesOutCommandsWithNothingToRun() {
    var gesture = WindowGesture(operation: .move, modifiers: [.fn])
    gesture.commands = [GestureCommand(on: .begin, run: ""), GestureCommand(on: .end, run: "true")]
    let commands = gesture.exportValue["commands"] as? [[String: String]]
    #expect(commands == [["on": "end", "run": "true"]])
  }
}
