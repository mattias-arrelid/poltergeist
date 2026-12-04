import AppKit
// For `kAXTrustedCheckOptionPrompt`, a C global Swift 6 otherwise refuses
// as not concurrency-safe. Only this file reads it.
@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation
import PoltergeistCore

/// The permission Poltergeist needs to move and resize other apps' windows:
/// everything the app asks macOS about it, and the way to System Settings.
/// What to do with the answers is decided in Core (`PermissionPane`,
/// `PermissionStep`); the windows word it (`DisplayNames.swift`).
enum Permission {
  /// Whether the permission is granted, as the windows report it. Never for
  /// deciding whether to make an Accessibility call: from macOS 27.3 the
  /// permission can cover some applications and not others, and only the
  /// call's own answer says which (`AccessibilityFailure`).
  ///
  /// `AXIsProcessTrusted()` alone is not to be believed when it says yes:
  /// after the grant was taken away (`tccutil reset`, macOS 27.2) it went on
  /// answering true for the rest of the run, while every Accessibility call
  /// was refused. So a yes is confirmed by one real call, to the Dock.
  static var isGranted: Bool {
    AXIsProcessTrusted() && !isRefusedByDock
  }

  /// Whether macOS refuses an Accessibility question about the Dock: always
  /// running, quick to answer, and never Poltergeist itself, so this is safe
  /// on any thread. With no Dock to ask, nothing is known to be refused.
  private static var isRefusedByDock: Bool {
    guard
      let dock = NSRunningApplication.runningApplications(
        withBundleIdentifier: dockBundleIdentifier
      ).first
    else { return false }
    let element = AXUIElementCreateApplication(dock.processIdentifier)
    AXUIElementSetMessagingTimeout(element, AXWindow.messagingTimeout)
    var role: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
    return AccessibilityFailure(error) == .notPermitted
  }

  /// The SDK declares no constant for the Dock's bundle identifier.
  private static let dockBundleIdentifier = "com.apple.dock"

  /// Whether macOS lets Poltergeist post events, as the virtual press does.
  /// A TCC service of its own (PostEvent), listed with the permission in
  /// System Settings but not always granted with it: an MDM grant of
  /// Accessibility, for one, does not cover it (Apple Developer Forums
  /// thread 858535).
  static var mayPostEvents: Bool { CGPreflightPostEventAccess() }

  /// The pane on the macOS this runs on.
  static var pane: PermissionPane {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    return PermissionPane(macOSMajor: version.majorVersion, minor: version.minorVersion)
  }

  /// Never at launch, only from the settings window's button.
  @MainActor
  static func perform(_ step: PermissionStep) {
    switch step {
    case .ask:
      ask()
    case .openSettings:
      openSettings()
    case .askAndOpenSettings:
      ask()
      openSettings()
    }
  }

  private static func ask() {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(options)
  }

  @MainActor
  private static func openSettings() {
    guard let url = URL(string: pane.settingsURL) else { return }
    NSWorkspace.shared.open(url)
  }
}
