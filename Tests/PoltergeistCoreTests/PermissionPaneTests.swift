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

  @Test func whereMacOSShowsADialogTheButtonAsksOnceThenLeadsToSystemSettings() {
    #expect(PermissionStep.next(isGranted: false, hasAsked: false, pane: older) == .ask)
    #expect(PermissionStep.next(isGranted: false, hasAsked: true, pane: older) == .openSettings)
    #expect(PermissionStep.next(isGranted: true, hasAsked: false, pane: older) == .openSettings)
  }

  @Test func whereItShowsNothingTheFirstClickAlsoOpensSystemSettings() {
    #expect(
      PermissionStep.next(isGranted: false, hasAsked: false, pane: newer) == .askAndOpenSettings)
    #expect(PermissionStep.next(isGranted: false, hasAsked: true, pane: newer) == .openSettings)
    #expect(PermissionStep.next(isGranted: true, hasAsked: false, pane: newer) == .openSettings)
  }
}
