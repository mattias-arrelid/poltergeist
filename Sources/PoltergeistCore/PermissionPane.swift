/// Where System Settings keeps the switch that lets Poltergeist move and
/// resize other apps' windows. macOS has renamed it more than once, so the
/// windows and the docs say what the user will actually find.
///
/// The permission behind it is the same one throughout: the Accessibility
/// API (`AXIsProcessTrusted`, the TCC service `tccutil` calls
/// `Accessibility`). Only where System Settings lists it changes.
public enum PermissionPane: Equatable, Sendable {
  /// macOS 27.0 to 27.2: Accessibility, renamed.
  case deviceControlAndDataAccess
  /// macOS 27.3 and later. The old list is split in two: assistive tools
  /// (screen readers, voice control) stay under Accessibility, and apps that
  /// control other apps, Poltergeist among them, are listed here.
  case systemAndAppProtectionOverride

  public init(macOSMajor major: Int, minor: Int) {
    self = (major, minor) >= (27, 3) ? .systemAndAppProtectionOverride : .deviceControlAndDataAccess
  }

  /// As System Settings spells it.
  public var name: String {
    switch self {
    case .deviceControlAndDataAccess: "Device Control and Data Access"
    case .systemAndAppProtectionOverride: "System & App Protection Override"
    }
  }

  /// The way there from the top of System Settings.
  public var path: String { "Privacy & Security → \(name)" }
}
