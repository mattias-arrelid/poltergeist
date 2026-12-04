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

  /// Whether asking for the permission (`AXIsProcessTrustedWithOptions` with
  /// its prompt option) shows macOS's dialog. On 27.3 it shows nothing:
  /// tccd logs that Accessibility "does not allow prompting" (measured on
  /// beta 2, CapSoftware/Cap#4424; see docs/macos-27.3.md).
  public var showsPrompt: Bool {
    self == .deviceControlAndDataAccess
  }

  /// The address that opens the pane. The anchor is undocumented; on 27.3
  /// beta 2 it was reported to open System & App Protection Override.
  public var settingsURL: String {
    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
  }
}

/// What the permission button does when clicked.
public enum PermissionStep: Equatable, Sendable {
  /// Ask macOS. It shows its own dialog, which adds Poltergeist to the list
  /// in System Settings and offers to open it.
  case ask
  /// Go straight to the list.
  case openSettings
  /// Ask macOS, which shows nothing but may add Poltergeist to the list,
  /// and open the list: one click, one thing on screen.
  case askAndOpenSettings

  /// One thing on screen per click. Where macOS shows a dialog, asking is
  /// that thing: it has its own "Open System Settings" button, so opening
  /// the pane as well would put two things up. It shows the dialog only once
  /// per launch, so after asking, or once the permission is granted, the
  /// button is a plain shortcut to the pane.
  public static func next(isGranted: Bool, hasAsked: Bool, pane: PermissionPane) -> Self {
    if isGranted || hasAsked { return .openSettings }
    return pane.showsPrompt ? .ask : .askAndOpenSettings
  }
}
