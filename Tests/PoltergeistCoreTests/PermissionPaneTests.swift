import Testing

@testable import PoltergeistCore

@Suite struct PermissionPaneTests {
  @Test func thePathStartsWherePrivacySettingsAre() {
    #expect(PermissionPane.path == "Privacy & Security → System & App Protection Override")
  }
}

@Suite struct PermissionStepTests {
  private func step(
    granted: Bool = false, listed: Bool?, asked: Bool = false
  ) -> PermissionStep {
    PermissionStep.next(isGranted: granted, isListed: listed, hasAsked: asked)
  }

  /// Asked first, or the pane does not offer Poltergeist.
  @Test func whilePoltergeistIsNotListedTheButtonAsksAndOpensThePane() {
    #expect(step(listed: false) == .askAndOpenSettings)
  }

  @Test func onceListedTheButtonOnlyOpensThePane() {
    #expect(step(listed: true) == .openSettings)
    #expect(step(granted: true, listed: true) == .openSettings)
  }

  /// The list is current, so it counts for more than having asked.
  @Test func removedFromTheListAfterAskingTheButtonAsksAgain() {
    #expect(step(listed: false, asked: true) == .askAndOpenSettings)
  }

  @Test func whereTheListCannotBeToldAskingOnceCountsAsListed() {
    #expect(step(listed: nil) == .askAndOpenSettings)
    #expect(step(listed: nil, asked: true) == .openSettings)
    #expect(step(granted: true, listed: nil) == .openSettings)
  }
}
