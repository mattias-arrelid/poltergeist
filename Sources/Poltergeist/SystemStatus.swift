import AppKit
import Observation
import ServiceManagement
import Synchronization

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
  private(set) var isGranted = Permission.isGranted
  /// Whether Poltergeist is in the list in System Settings, switched on or
  /// off; `nil` if that cannot be told. Decides what the button does.
  private(set) var isListed = Permission.isListed
  private(set) var mayPostEvents = Permission.mayPostEvents
  private(set) var mayListenToInput = Permission.mayListenToInput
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
  init(isGranted: Bool, isListed: Bool?) {
    self.isGranted = isGranted
    self.isListed = isListed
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
    let granted = Permission.isGranted
    Permission.lastKnownGranted.store(granted, ordering: .relaxed)
    if granted != isGranted { isGranted = granted }
    // Asking adds Poltergeist to the list, and tccd announces that too.
    let listed = Permission.isListed
    if listed != isListed { isListed = listed }
    let post = Permission.mayPostEvents
    if post != mayPostEvents { mayPostEvents = post }
    let listen = Permission.mayListenToInput
    if listen != mayListenToInput { mayListenToInput = listen }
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
