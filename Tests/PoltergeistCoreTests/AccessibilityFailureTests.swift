import Testing

@testable import PoltergeistCore

@Suite struct AccessibilityFailureTests {
  @Test func successIsNoFailure() {
    #expect(AccessibilityFailure(code: 0) == nil)
  }

  @Test func aRefusalByMacOSIsTheOneThatMeansNoPermission() {
    #expect(AccessibilityFailure(code: -25211) == .notPermitted)
    #expect(AccessibilityFailure(code: -25204) == .noAnswer)
    #expect(AccessibilityFailure(code: -25202) == .gone)
  }

  @Test func everyUnsupportedKindReadsTheSame() {
    for code: Int32 in [-25205, -25206, -25208, -25213] {
      #expect(AccessibilityFailure(code: code) == .unsupported)
    }
  }

  @Test func anUnknownCodeIsKeptForTheLog() {
    #expect(AccessibilityFailure(code: -25200) == .other(-25200))
    #expect(AccessibilityFailure.other(-25200).reason == "of Accessibility error -25200")
  }

  @Test func theReasonCompletesASentence() {
    #expect(
      AccessibilityFailure.notPermitted.reason == "macOS does not let Poltergeist control it")
  }
}
