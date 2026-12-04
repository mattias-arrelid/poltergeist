import Testing

@testable import PoltergeistCore

@Suite struct PermissionPaneTests {
  @Test func macOS27UpToPoint2CallsItDeviceControl() {
    for minor in 0...2 {
      #expect(PermissionPane(macOSMajor: 27, minor: minor) == .deviceControlAndDataAccess)
    }
  }

  @Test func fromMacOS27Point3ItIsTheOverride() {
    #expect(PermissionPane(macOSMajor: 27, minor: 3) == .systemAndAppProtectionOverride)
    #expect(PermissionPane(macOSMajor: 27, minor: 4) == .systemAndAppProtectionOverride)
    #expect(PermissionPane(macOSMajor: 28, minor: 0) == .systemAndAppProtectionOverride)
  }

  @Test func thePathStartsWherePrivacySettingsAre() {
    #expect(
      PermissionPane.deviceControlAndDataAccess.path
        == "Privacy & Security → Device Control and Data Access")
    #expect(
      PermissionPane.systemAndAppProtectionOverride.path
        == "Privacy & Security → System & App Protection Override")
  }
}

@Suite struct PermissionStepTests {
  let older = PermissionPane.deviceControlAndDataAccess
  let newer = PermissionPane.systemAndAppProtectionOverride

  private func step(
    granted: Bool = false, listed: Bool?, asked: Bool = false, on pane: PermissionPane
  ) -> PermissionStep {
    PermissionStep.next(isGranted: granted, isListed: listed, hasAsked: asked, pane: pane)
  }

  @Test func whereMacOSShowsADialogTheButtonAsksWhilePoltergeistIsNotListed() {
    #expect(step(listed: false, on: older) == .ask)
  }

  /// Where the list cannot be told, having asked stands in for it: asking
  /// puts Poltergeist in the list, and a second ask would show nothing.
  @Test func whereTheListCannotBeToldAskingOnceCountsAsListed() {
    for pane in [older, newer] {
      #expect(step(listed: nil, on: pane) != .openSettings)
      #expect(step(listed: nil, asked: true, on: pane) == .openSettings)
    }
  }

  /// Removed from the list after asking, Poltergeist gets the dialog again
  /// (or the pane, where there is none): the list says so, and it is
  /// current.
  @Test func removedFromTheListAfterAskingTheButtonAsksAgain() {
    #expect(step(listed: false, asked: true, on: older) == .ask)
    #expect(step(listed: false, asked: true, on: newer) == .askAndOpenSettings)
  }

  @Test func whereItShowsNothingTheFirstClickAlsoOpensSystemSettings() {
    #expect(step(listed: false, on: newer) == .askAndOpenSettings)
  }

  /// Switched off in the list, Poltergeist gets no dialog: asking would put
  /// nothing on screen.
  @Test func onceListedTheButtonLeadsToSystemSettings() {
    for pane in [older, newer] {
      #expect(step(listed: true, on: pane) == .openSettings)
      #expect(step(granted: true, listed: true, on: pane) == .openSettings)
    }
  }

  @Test func whereTheListCannotBeReadTheFirstClickAsks() {
    #expect(step(listed: nil, on: older) == .ask)
    #expect(step(listed: nil, on: newer) == .askAndOpenSettings)
    #expect(step(granted: true, listed: nil, on: older) == .openSettings)
  }
}
