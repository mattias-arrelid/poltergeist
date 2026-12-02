import CoreGraphics
import Testing

@testable import PoltergeistCore

@Suite struct ModifierSetTests {
  @Test func namesRoundTrip() {
    let set: ModifierSet = [.shift, .fn, .option]
    #expect(set.names == ["fn", "option", "shift"])
    #expect(ModifierSet(names: set.names) == set)
  }

  @Test(arguments: [
    ("fn+ctrl+opt", ModifierSet([.fn, .control, .option])),
    ("Fn Control Option", ModifierSet([.fn, .control, .option])),
    ("cmd,alt", ModifierSet([.command, .option])),
    ("globe + shift", ModifierSet([.fn, .shift])),
    ("", ModifierSet([])),
  ])
  func parsesStrings(input: String, expected: ModifierSet) {
    #expect(ModifierSet(string: input) == expected)
  }

  @Test func rejectsUnknownNames() {
    #expect(ModifierSet(names: ["fn", "hyper"]) == nil)
    #expect(ModifierSet(string: "ctrl+optoin") == nil)
  }

  @Test func parsesPreferenceValues() {
    #expect(ModifierSet(preferenceValue: ["fn", "cmd"]) == [.fn, .command])
    #expect(ModifierSet(preferenceValue: "fn cmd") == [.fn, .command])
    #expect(ModifierSet(preferenceValue: nil) == nil)
    #expect(ModifierSet(preferenceValue: 42) == nil)
    #expect(ModifierSet(preferenceValue: ["fn", 1] as [Any]) == nil)
  }
}
