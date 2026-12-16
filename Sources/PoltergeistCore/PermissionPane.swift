/// Where System Settings lists the apps that may control other apps,
/// Poltergeist among them. macOS has renamed it more than once, so the
/// windows and the docs say what the user will actually find.
///
/// The permission behind it is the Accessibility API's throughout (the TCC
/// service `tccutil` calls `Accessibility`). Only where System Settings lists
/// it changes.
public enum PermissionPane {
  /// As System Settings spells it.
  public static let name = "System & App Protection Override"

  /// The way there from the top of System Settings.
  public static let path = "Privacy & Security → \(name)"

  /// The address that opens the pane. The anchor is undocumented; it opens
  /// this pane on 27.3 (measured on 26C62).
  public static let settingsURL =
    "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
}

/// What the permission button does when clicked. It opens the pane either
/// way: macOS shows no dialog of its own for this permission.
public enum PermissionStep: Equatable, Sendable {
  /// Ask macOS first, which puts Poltergeist under + ▸ Recently Requested in
  /// the pane; opened without asking, the pane does not offer it.
  case askAndOpenSettings
  case openSettings

  /// - Parameters:
  ///   - isListed: whether Poltergeist is in the list, or `nil` where that
  ///     cannot be told. It is current: removed from the list, Poltergeist
  ///     asks again.
  ///   - hasAsked: whether it was asked during this launch, which stands in
  ///     for `isListed` where that cannot be told.
  public static func next(isGranted: Bool, isListed: Bool?, hasAsked: Bool) -> Self {
    isGranted || (isListed ?? hasAsked) ? .openSettings : .askAndOpenSettings
  }
}
