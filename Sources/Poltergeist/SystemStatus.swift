import AppKit
import Observation
import PoltergeistCore
import ServiceManagement

/// An application Poltergeist may not control under a grant for chosen apps,
/// which a gesture was just refused on.
struct RefusedApp: Equatable {
  let bundleIdentifier: String
  let name: String
  let url: URL?

  init(bundleIdentifier: String) {
    self.bundleIdentifier = bundleIdentifier
    url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    name =
      NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first?
      .localizedName ?? url?.deletingPathExtension().lastPathComponent
      ?? bundleIdentifier
  }
}

/// Facts about the system that the windows show: the permission (and
/// whether it covers posting events), the macOS window dragging setting, and
/// the login item. The permission is re-read whenever tccd says a permission
/// changed, so it is current with no window open. The other two cannot be
/// observed, and are polled while a window is open; so is the permission,
/// in case that undocumented notification does not come: a window is where
/// the user grants it, and must not go on asking for it afterwards.
@MainActor
@Observable
final class SystemStatus {
  /// How far the permission goes.
  private(set) var grant = Permission.grant
  /// Whether gestures may act on other apps' windows at all: every app's,
  /// or those of the apps chosen in System Settings.
  var isGranted: Bool { grant.mayAsk }
  /// The application a gesture was last refused on for not being one of the
  /// chosen apps, until Poltergeist may control it.
  private(set) var refusedApp: RefusedApp?
  /// Whether Poltergeist is in the list in System Settings; `nil` if that
  /// cannot be told. Decides what the button does.
  private(set) var isListed = Permission.isListed
  /// Whether macOS has been asked for the permission during this launch.
  @ObservationIgnored private var hasAsked = false
  private(set) var mayPostEvents = Permission.mayPostEvents
  private(set) var systemDrag = SystemDragGesture.state
  private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled

  @ObservationIgnored private var timer: Timer?

  /// How often what cannot be observed is read while a window is open.
  private static let pollInterval: TimeInterval = 2

  init() {
    Permission.observeChanges { [weak self] in
      traceDetail("a permission changed:\n  " + Permission.report.joined(separator: "\n  "))
      self?.refreshPermission()
    }
  }

  /// For `--render-ui`: the permission and the list as given, whatever tccd
  /// says, so the rows shown only without them can be looked at.
  init(grant: PermissionGrant, isListed: Bool?, refusedApp: RefusedApp? = nil) {
    self.grant = grant
    self.isListed = isListed
    self.refusedApp = refusedApp
  }

  /// The permission button: leads to the pane in System Settings, where the
  /// user grants the permission or changes how far it goes.
  func openPermission() {
    let step = PermissionStep.next(isGranted: isGranted, isListed: isListed, hasAsked: hasAsked)
    if step == .askAndOpenSettings { hasAsked = true }
    Permission.perform(step)
  }

  /// A gesture was refused on the application with `bundleIdentifier`: it
  /// is not one of the chosen apps.
  func refused(_ bundleIdentifier: String) {
    let app = RefusedApp(bundleIdentifier: bundleIdentifier)
    if app != refusedApp { refusedApp = app }
  }

  /// Call when the first of the app's windows opens and when the last one
  /// closes.
  func setWindowsOpen(_ isOpen: Bool) {
    timer?.invalidate()
    timer = nil
    guard isOpen else { return }
    poll()
    let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.poll() }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  /// Reads what cannot be observed. Assigns only what changed, so views are
  /// not redrawn for nothing.
  private func poll() {
    refreshPermission()
    // Also picks up `defaults write -g ...` done elsewhere.
    let drag = SystemDragGesture.state
    if drag != systemDrag { systemDrag = drag }
    let login = SMAppService.mainApp.status == .enabled
    if login != launchesAtLogin { launchesAtLogin = login }
  }

  private func refreshPermission() {
    let grant = Permission.refresh()
    if grant != self.grant { self.grant = grant }
    // Asking adds Poltergeist to the list, and tccd announces that too.
    let listed = Permission.isListed
    if listed != isListed { isListed = listed }
    if let app = refusedApp, Permission.mayControl(app.bundleIdentifier) { refusedApp = nil }
    let post = Permission.mayPostEvents
    if post != mayPostEvents { mayPostEvents = post }
  }

  func setSystemDrag(_ enabled: Bool) {
    let isWritten = SystemDragGesture.set(enabled)
    poll()
    if !isWritten {
      traceError(
        "could not \(enabled ? "turn on" : "turn off") macOS native window dragging: the change "
          + "was not written to the global preferences")
    }
  }

  /// - Returns: what went wrong, if anything did.
  func setLaunchesAtLogin(_ enable: Bool) -> String? {
    defer { poll() }
    do {
      if enable {
        try SMAppService.mainApp.register()
      } else {
        try SMAppService.mainApp.unregister()
      }
      return nil
    } catch {
      return "Could not change login item: \(error.localizedDescription)"
    }
  }
}
