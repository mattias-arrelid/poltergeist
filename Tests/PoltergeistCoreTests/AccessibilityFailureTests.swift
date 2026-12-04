import Testing

@testable import PoltergeistCore

@Suite struct AccessibilityFailureTests {
  @Test func theReasonCompletesASentence() {
    #expect(
      AccessibilityFailure.notPermitted.reason == "macOS does not let Poltergeist control it")
  }

  @Test func notAskingSaysWhyRatherThanBlamingMacOS() {
    #expect(
      AccessibilityFailure.withoutPermission.reason == "Poltergeist does not have the permission")
  }

  @Test func onlyMissingPermissionIsTheUsersToFix() {
    #expect(AccessibilityFailure.notPermitted.wantsThePermission)
    #expect(AccessibilityFailure.withoutPermission.wantsThePermission)
    #expect(!AccessibilityFailure.noAnswer.wantsThePermission)
    #expect(!AccessibilityFailure.other(-1).wantsThePermission)
  }
}
