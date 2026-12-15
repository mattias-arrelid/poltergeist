import AppKit
// For `kAXTrustedCheckOptionPrompt`, a C global Swift 6 otherwise refuses
// as not concurrency-safe. Only this file reads it.
@preconcurrency import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import PoltergeistCore
import Synchronization
import notify

extension PermissionGrant: AtomicRepresentable {}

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
  /// every call was refused. And it is not only a question: asked while
  /// Poltergeist is not trusted, it registers the attempt, and macOS adds
  /// Poltergeist to the list, switched off (`_hasAuthorizationForControlComputer`
  /// calls `__AXRegisterControlComputerAccess`; seen on macOS 27.2.1, where
  /// copying the settings put a removed Poltergeist back in the list). It is
  /// used only if tccd cannot be asked.
  static var isGranted: Bool {
    tccAllows(accessibilityService) ?? AXIsProcessTrusted()
  }

  /// How far the permission goes: for every application, for the ones the
  /// user chose (macOS 27.3), or not at all. What the windows show, and
  /// whether other applications may be asked anything.
  static var grant: PermissionGrant {
    // The list is asked about only where it matters: each is a question to
    // tccd, and this is asked at every gesture's begin.
    let isAllowedForAll = isGranted
    return PermissionGrant(
      isAllowedForAll: isAllowedForAll, isListed: isAllowedForAll ? true : isListed, pane: pane)
  }

  /// `grant` as last read, for any thread: whether other applications
  /// may be asked anything at all, and whether each must be checked first
  /// (`AXWindow.find`). Kept by `SystemStatus`,
  /// which reads it again whenever tccd says a permission changed, and read
  /// afresh at every gesture's begin (`WindowDriver`), so that a missed
  /// announcement costs at most the inspector's view of one window.
  ///
  /// No application is asked while tccd says no, because an application
  /// asked then goes on refusing: granted while Poltergeist ran, every
  /// gesture on a window it had already tried was refused until Poltergeist
  /// restarted, while tccd and `AXIsProcessTrusted()` said yes. Posting
  /// `com.apple.accessibility.api` again after tccd's write, which clears
  /// what HIServices remembers about callers, did not help (measured on macOS
  /// 27.2.1). Asked only after the grant, they answer (as Rectangle and
  /// AeroSpace, which wait for the grant, find). The other way round, after a
  /// revoke some applications went on answering; Poltergeist now stops asking.
  ///
  /// Under a grant for chosen apps, an application is asked only once
  /// `mayControl` says it is one of them: one not chosen refuses, or under
  /// *Ask First* asks the user in mid-gesture.
  static let lastKnownGrant = Atomic<PermissionGrant>(grant)

  /// Whether Poltergeist may control the application with
  /// `bundleIdentifier`, because it may control every application or (macOS
  /// 27.3) the user chose this one: `AXIsProcessTrustedWithOptions` with
  /// `kAXTrustedCheckOptionTargetBundleIdentifier`, which is current (an app
  /// added in System Settings while Poltergeist ran was allowed at the next
  /// ask, 26C62). Before 27.3 there is no such check, and no grant for some
  /// apps only: the answer is the permission's, the same for every
  /// application. Asked only while Poltergeist is in the list: asked
  /// otherwise, the trust checks add it there.
  static func mayControl(_ bundleIdentifier: String) -> Bool {
    isTrusted(target: bundleIdentifier as CFString)
      ?? (lastKnownGrant.load(ordering: .relaxed) == .all)
  }

  /// Whether macOS lets Poltergeist post events, as the virtual press does.
  /// A TCC service of its own (PostEvent), listed with the permission in
  /// System Settings but not always granted with it: an MDM grant of
  /// Accessibility, for one, does not cover it (Apple Developer Forums
  /// thread 858535).
  static var mayPostEvents: Bool {
    coveredByThePermission(postEventService) ?? CGPreflightPostEventAccess()
  }

  /// Asks tccd whether `service` is allowed: by an entry of its own, or by
  /// the permission, which covers it without one. With the Accessibility
  /// grant and no entry for the service, tccd said no to the service while
  /// `CGPreflight…Access()` rightly said yes (measured on macOS 27.2).
  ///
  /// Not left to `CGPreflight…Access()`: like `AXIsProcessTrusted()`, it
  /// answers from a cache in this process, and after the permission was
  /// revoked it said yes until the app was restarted. It is used only if
  /// tccd cannot be asked.
  ///
  /// The permission is asked first, so while it is granted this is one
  /// question to tccd, not two.
  private static func coveredByThePermission(_ service: String) -> Bool? {
    guard let granted = tccAllows(accessibilityService) else { return nil }
    return granted || tccAllows(service) == true
  }

  /// Every answer macOS gives about the permissions, one line each: tccd's
  /// and the public checks', which have disagreed before. The public checks
  /// are labelled with how stale they can be (docs/permissions.md): they
  /// misled twice when read as current. `AXIsProcessTrusted()` is not in
  /// it: asking it adds Poltergeist to the list (see `isGranted`), and a
  /// report must not change what it reports. For a report from
  /// a macOS whose rules are not known yet. Asks tccd
  /// several times, about 10 ms each: not for anything frequent.
  static var report: [String] {
    let version = ProcessInfo.processInfo.operatingSystemVersion
    func answer(_ allowed: Bool?) -> String { allowed.map { $0 ? "yes" : "no" } ?? "cannot ask" }
    return [
      "macOS \(version.majorVersion).\(version.minorVersion).\(version.patchVersion): "
        + pane.path,
      "tccd \(accessibilityService): \(answer(tccAllows(accessibilityService)))",
      "tccd \(accessibilityService), in the list: " + answer(isListed)
        + (preflightAnswer.map { " (TCCAccessPreflightWithAuditToken \($0))" } ?? ""),
      "tccd \(postEventService), own entry: \(answer(tccAllows(postEventService)))",
      "tccd \(listenEventService), own entry: \(answer(tccAllows(listenEventService)))",
    ] + targetReport + [
      "CGPreflightPostEventAccess (cached in this process): "
        + answer(CGPreflightPostEventAccess()),
      "CGPreflightListenEventAccess (cached in this process): "
        + answer(CGPreflightListenEventAccess()),
    ]
  }

  /// What `AXIsProcessTrustedWithOptions` says with a target (macOS 27.3):
  /// for every application, and for each running one with a window of its
  /// own. Asked only while Poltergeist is in the list: asked otherwise, the
  /// trust checks add it there (see `isGranted`), and a report must not
  /// change what it reports. The answers are current (docs/permissions.md).
  private static var targetReport: [String] {
    let label = "AXIsProcessTrustedWithOptions with a target (27.3)"
    guard let allApplications = targetAllApplications else { return ["\(label): not available"] }
    guard isListed == true else { return ["\(label): not asked, Poltergeist is not in the list"] }
    let applications = NSWorkspace.shared.runningApplications
      .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
      .compactMap { application in
        application.bundleIdentifier.map { (application.localizedName ?? $0, $0) }
      }
      .sorted { $0.0 < $1.0 }
    let allowed = applications.filter { isTrusted(target: $0.1 as CFString) == true }
    let refused = applications.filter { isTrusted(target: $0.1 as CFString) != true }
    func names(_ list: [(String, String)]) -> String {
      list.isEmpty ? "none" : list.map(\.0).joined(separator: ", ")
    }
    return [
      "\(label), all applications: "
        + (isTrusted(target: allApplications) == true ? "yes" : "no"),
      "\(label), allowed: \(names(allowed))",
      "\(label), not allowed: \(names(refused))",
    ]
  }

  /// Asks macOS, with the prompt option, to let Poltergeist control the
  /// application with `bundleIdentifier`. For an app set to *Ask First* it
  /// brings up macOS's "Allow … to temporarily control …?"; for one not
  /// chosen it shows nothing (measured on 26C62). It answers at once, before
  /// the user does, so its answer says nothing.
  @MainActor
  static func askToControl(_ bundleIdentifier: String) {
    guard let key = targetOption else { return }
    let options =
      [key: bundleIdentifier as CFString, kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true]
      as CFDictionary
    _ = AXIsProcessTrustedWithOptions(options)
    trace("asked macOS to let Poltergeist control \(bundleIdentifier)")
  }

  /// `AXIsProcessTrustedWithOptions` with `kAXTrustedCheckOptionTargetBundleIdentifier`
  /// set to `target`, without the prompt; `nil` before macOS 27.3.
  private static func isTrusted(target: CFString) -> Bool? {
    guard let key = targetOption else { return nil }
    return AXIsProcessTrustedWithOptions([key: target] as CFDictionary)
  }

  /// `kAXTrustedCheckOptionTargetBundleIdentifier` and
  /// `kAXTrustedCheckTargetAllApplications`, new in macOS 27.3. Looked up at
  /// run time, by name, so that the app still builds with SDKs that do not
  /// declare them (the CodeQL job builds with Xcode 26) and runs where they
  /// are not; the header says to use the constant, not its value.
  ///
  /// `nonisolated(unsafe)`: constant strings, which Swift does not know are
  /// safe to share.
  private nonisolated(unsafe) static let targetOption =
    hiServicesString("kAXTrustedCheckOptionTargetBundleIdentifier")
  private nonisolated(unsafe) static let targetAllApplications =
    hiServicesString("kAXTrustedCheckTargetAllApplications")

  /// The `CFStringRef` HIServices exports under `symbol`.
  private static func hiServicesString(_ symbol: String) -> CFString? {
    guard let framework = dlopen(hiServicesPath, RTLD_LAZY),
      let address = dlsym(framework, symbol)
    else { return nil }
    return address.load(as: Unmanaged<CFString>?.self)?.takeUnretainedValue()
  }

  /// Where the Accessibility API lives. The SDK has no constant for the path.
  private static let hiServicesPath =
    "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices"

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

  /// Whether Poltergeist is in the list in System Settings, switched on or
  /// off; `nil` if tccd cannot be asked. macOS shows its dialog only while
  /// it is not (`PermissionStep`): once it is, asking shows nothing, so the
  /// button opens the pane instead.
  ///
  /// Asked of tccd with `TCCAccessPreflightWithAuditToken`, which answers 0
  /// for an entry switched on, 1 for one switched off and 2 for none, and
  /// follows an entry added or removed at once (macOS 27.2.1). Only whether
  /// there is an entry is taken from it, as AltTab (`lwouis/alt-tab-macos`)
  /// decides it: 2 is none, anything else one.
  ///
  /// Not `TCCAccessPreflight`, which takes no audit token: it keeps its
  /// first answer through the run. It still said Poltergeist was in the
  /// list after it was removed, so the button no longer asked; and still
  /// said it was not after asking had added it.
  static var isListed: Bool? {
    preflightAnswer.map { $0 != preflightNoEntry }
  }

  /// tccd's answer itself, for the report.
  private static var preflightAnswer: Int32? {
    tccAccessPreflight.map { $0(accessibilityService as CFString, ownAuditToken, nil) }
  }

  /// `TCCAccessPreflightWithAuditToken`'s answer while there is no entry,
  /// as measured; TCC.framework declares no names for its answers.
  private static let preflightNoEntry: Int32 = 2

  // MARK: Private to macOS
  //
  // No public API says whether a permission is granted now: the public
  // checks above answer from caches. `TCCAccessCheckAuditToken` asks tccd
  // each time (about 5 ms), and `TCCAccessPreflightWithAuditToken` whether
  // there is an entry at all. They are private, exported by TCC.framework since macOS
  // 10.11 at least, and used by AltTab for the same reasons. They are
  // looked up at run time, not linked, so that if they are ever gone the
  // app starts as before and falls back on the public checks.

  /// tccd's names for the services. The SDK does not declare them.
  private static let accessibilityService = "kTCCServiceAccessibility"
  private static let postEventService = "kTCCServicePostEvent"
  private static let listenEventService = "kTCCServiceListenEvent"

  /// Posted by tccd after every change to a permission. Undocumented; the
  /// SDK declares no constant for it.
  private static let changeNotification = "com.apple.tcc.access.changed"

  /// Where the function lives. The SDK has no constant for the path.
  private static let tccFrameworkPath = "/System/Library/PrivateFrameworks/TCC.framework/TCC"
  private static let tccAccessCheckSymbol = "TCCAccessCheckAuditToken"
  private static let tccAccessPreflightSymbol = "TCCAccessPreflightWithAuditToken"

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

  /// `int TCCAccessPreflightWithAuditToken(CFStringRef service,
  /// audit_token_t token, CFDictionaryRef options)`: whether the process
  /// `token` names has an entry in `service`'s list (see `isListed`). Called
  /// with C's calling convention.
  private typealias TCCAccessPreflight =
    @convention(c) (CFString, audit_token_t, CFDictionary?) -> Int32

  private static let tccAccessPreflight: TCCAccessPreflight? = {
    guard let framework = dlopen(tccFrameworkPath, RTLD_LAZY),
      let symbol = dlsym(framework, tccAccessPreflightSymbol)
    else { return nil }
    return unsafeBitCast(symbol, to: TCCAccessPreflight.self)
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

  @MainActor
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
