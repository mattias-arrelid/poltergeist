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
