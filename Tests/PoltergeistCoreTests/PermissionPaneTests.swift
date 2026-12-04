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

  /// Asking puts Poltergeist in the list, but `isListed` may go on saying
  /// it is not: the answer behind it kept its first value through a grant.
  /// A second ask would put nothing on screen.
  @Test func afterAskingTheButtonLeadsToSystemSettingsWhateverTheListSays() {
    for pane in [older, newer] {
      for listed in [false, true, nil] as [Bool?] {
        #expect(step(listed: listed, asked: true, on: pane) == .openSettings)
      }
    }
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
