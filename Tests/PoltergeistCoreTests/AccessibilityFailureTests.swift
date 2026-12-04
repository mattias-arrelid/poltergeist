import Testing

@testable import PoltergeistCore

@Suite struct AccessibilityFailureTests {
  @Test func theReasonCompletesASentence() {
    #expect(
      AccessibilityFailure.notPermitted.reason == "macOS does not let Poltergeist control it")
  }

  @Test func anUnknownErrorIsKeptForTheLog() {
    #expect(AccessibilityFailure.other(-1).reason == "of Accessibility error -1")
  }
}
