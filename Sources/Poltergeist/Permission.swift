import AppKit
// For `kAXTrustedCheckOptionPrompt`, a C global Swift 6 otherwise refuses
// as not concurrency-safe. Only this file reads it.
@preconcurrency import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import PoltergeistCore
import notify

/// The permission Poltergeist needs to move and resize other apps' windows:
/// everything the app asks macOS about it, and the way to System Settings.
/// What to do with the answers is decided in Core (`PermissionPane`,
/// `PermissionStep`); the windows word it (`DisplayNames.swift`).
enum Permission {
  /// Whether the permission is granted. For telling the user, never for
  /// deciding whether to make an Accessibility call: from macOS 27.3 the
  /// permission can cover some applications and not others, and only the
  /// call's own answer says which (`AccessibilityFailure`).
  ///
  /// Asked of tccd, which keeps the permissions. `AXIsProcessTrusted()`
  /// answers from a cache in this process, refreshed only when System
  /// Settings posts a notification of its own, before tccd has written the
  /// change: after `tccutil reset` it said yes for the rest of the run while
  /// every call was refused. It is used only if tccd cannot be asked.
  static var isGranted: Bool {
    tccAllows(accessibilityService) ?? AXIsProcessTrusted()
  }

  /// Whether macOS lets Poltergeist post events, as the virtual press does.
  /// A TCC service of its own (PostEvent), listed with the permission in
  /// System Settings but not always granted with it: an MDM grant of
  /// Accessibility, for one, does not cover it (Apple Developer Forums
  /// thread 858535).
  ///
  /// Not asked of tccd as the permission is: tccd's PostEvent entry is only
  /// one of the ways to be allowed. A process with the Accessibility grant
  /// and no PostEvent entry may post, and tccd answered no for it while this
  /// answered yes (measured on macOS 27.2).
  static var mayPostEvents: Bool { CGPreflightPostEventAccess() }

  /// Whether macOS lets Poltergeist listen to input from other apps (Input
  /// Monitoring, TCC service ListenEvent). Not needed so far: the global
  /// monitors see the keys with the permission alone. On macOS 27.3,
  /// listen-only event taps need it (docs/macos-27.3.md), and the monitors
  /// may too. As with posting, the permission covers it without an entry of
  /// its own: tccd said no while this said yes (measured on macOS 27.2).
  static var mayListenToInput: Bool { CGPreflightListenEventAccess() }

  /// Every answer macOS gives about the permissions, one line each: tccd's
  /// and the public checks', which have disagreed before. For a report from
  /// a macOS whose rules are not known yet (docs/macos-27.3.md). Asks tccd
  /// three times, about 10 ms each: not for anything frequent.
  static var report: [String] {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    func answer(_ allowed: Bool?) -> String { allowed.map { $0 ? "yes" : "no" } ?? "cannot ask" }
    return [
      "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion): "
        + pane.path,
      "tccd \(accessibilityService): \(answer(tccAllows(accessibilityService)))",
      "tccd \(postEventService): \(answer(tccAllows(postEventService)))",
      "tccd \(listenEventService): \(answer(tccAllows(listenEventService)))",
      "AXIsProcessTrusted: \(answer(AXIsProcessTrusted()))",
      "CGPreflightPostEventAccess: \(answer(CGPreflightPostEventAccess()))",
      "CGPreflightListenEventAccess: \(answer(CGPreflightListenEventAccess()))",
    ]
  }

  /// Has every application drop what it remembers about whether Poltergeist
  /// may control it. Call once tccd has the change written.
  ///
  /// Each application that answers Accessibility calls keeps, per caller,
  /// whether the caller is allowed (`_gPortAccessStatusCache` in HIServices),
  /// and forgets it only when the caller's process ends or when the
  /// distributed notification `com.apple.accessibility.api` arrives. System
  /// Settings posts that before tccd has written the change, and while it
  /// asks for Touch ID or a password the write comes late: a call in between
  /// (the inspector asks about the window under the pointer ten times a
  /// second) gets the old answer, which the application then keeps. Granted
  /// while Poltergeist ran, gestures were refused until it restarted; revoked,
  /// some applications' windows still moved (measured on macOS 27.2.1).
  /// Posting the notification again after the write makes every application
  /// ask tccd afresh, as System Settings meant it to.
  static func announceChange() {
    DistributedNotificationCenter.default().postNotificationName(
      Notification.Name(accessibilityChangeNotification), object: nil, userInfo: nil,
      deliverImmediately: true)
  }

  /// Calls `handler` on the main thread whenever a permission changes, any
  /// app's: tccd says nothing about which. It posts the Darwin notification
  /// about 30 ms after each change it writes and not while idle (measured by
  /// AltTab, `lwouis/alt-tab-macos`; here, on macOS 27.2, five switches
  /// toggled in System Settings gave five posts). The name is undocumented;
  /// without it the status is read again only while a window is open
  /// (`SystemStatus`'s poll).
  @MainActor
  static func observeChanges(_ handler: @escaping @MainActor () -> Void) {
    var token: Int32 = 0
    notify_register_dispatch(changeNotification, &token, .main) { _ in
      MainActor.assumeIsolated { handler() }
    }
  }

  /// Asks tccd whether this process has `service`. `nil` if the function is
  /// not there to ask.
  private static func tccAllows(_ service: String) -> Bool? {
    guard let check = tccAccessCheck else { return nil }
    return check(service as CFString, ownAuditToken, nil)
  }

  /// The app, to be dragged into the list in System Settings, which adds it
  /// as + would. `nil` for a bare binary, as Xcode runs it: there is no app
  /// to add, and the list only takes apps.
  static var applicationURL: URL? {
    let url = Bundle.main.bundleURL
    return url.pathExtension == "app" ? url : nil
  }

  // MARK: Private to macOS
  //
  // No public API says whether a permission is granted now: the public
  // checks above answer from caches. `TCCAccessCheckAuditToken` asks tccd
  // each time (about 10 ms). It is private, exported by TCC.framework since
  // macOS 10.11 at least, and used by AltTab for the same reason. It is
  // looked up at run time, not linked, so that if it is ever gone the app
  // starts as before and falls back on the public checks.

  /// tccd's names for the services. The SDK does not declare them.
  private static let accessibilityService = "kTCCServiceAccessibility"
  private static let postEventService = "kTCCServicePostEvent"
  private static let listenEventService = "kTCCServiceListenEvent"

  /// Posted by tccd after every change to a permission. Undocumented; the
  /// SDK declares no constant for it.
  private static let changeNotification = "com.apple.tcc.access.changed"

  /// What HIServices listens to, to forget who may make Accessibility calls.
  /// Undocumented; the SDK declares no constant for it.
  private static let accessibilityChangeNotification = "com.apple.accessibility.api"

  /// Where the function lives. The SDK has no constant for the path.
  private static let tccFrameworkPath = "/System/Library/PrivateFrameworks/TCC.framework/TCC"
  private static let tccAccessCheckSymbol = "TCCAccessCheckAuditToken"

  /// `Boolean TCCAccessCheckAuditToken(CFStringRef service,
  /// audit_token_t token, CFDictionaryRef options)`, a C function: called
  /// with C's calling convention through this type.
  private typealias TCCAccessCheck = @convention(c) (CFString, audit_token_t, CFDictionary?) -> Bool

  private static let tccAccessCheck: TCCAccessCheck? = {
    guard let framework = dlopen(tccFrameworkPath, RTLD_LAZY),
      let symbol = dlsym(framework, tccAccessCheckSymbol)
    else { return nil }
    return unsafeBitCast(symbol, to: TCCAccessCheck.self)
  }()

  /// This process's audit token: how tccd tells who is asking.
  private static let ownAuditToken: audit_token_t = {
    var token = audit_token_t()
    var count = mach_msg_type_number_t(
      MemoryLayout<audit_token_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &token) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_AUDIT_TOKEN), $0, &count)
      }
    }
    return token
  }()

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
