import AppKit
import Observation
import ServiceManagement

/// Facts about the system that the windows show and that cannot be
/// observed, only asked for: the permission (and whether it covers posting
/// events), the macOS window dragging setting, and the login item. Polled
/// while a window is open.
@MainActor
@Observable
final class SystemStatus {
  private(set) var isGranted = Permission.isGranted
  private(set) var mayPostEvents = Permission.mayPostEvents
  private(set) var systemDrag = SystemDragGesture.state
  private(set) var launchesAtLogin = SMAppService.mainApp.status == .enabled

  @ObservationIgnored private var openWindows = 0
  @ObservationIgnored private var timer: Timer?

  /// Call when one of the app's windows opens or closes.
  func window(isOpen: Bool) {
    openWindows = max(0, openWindows + (isOpen ? 1 : -1))
    timer?.invalidate()
    timer = nil
    guard openWindows > 0 else { return }
    refresh()
    let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.refresh() }
    }
    RunLoop.main.add(timer, forMode: .common)
    self.timer = timer
  }

  /// Assigns only what changed, so views are not redrawn for nothing.
  func refresh() {
    let granted = Permission.isGranted
    if granted != isGranted { isGranted = granted }
    let post = Permission.mayPostEvents
    if post != mayPostEvents { mayPostEvents = post }
    // Also picks up `defaults write -g ...` done elsewhere.
    let drag = SystemDragGesture.state
    if drag != systemDrag { systemDrag = drag }
    let login = SMAppService.mainApp.status == .enabled
    if login != launchesAtLogin { launchesAtLogin = login }
  }

  func setSystemDrag(_ enabled: Bool) {
    SystemDragGesture.set(enabled)
    refresh()
  }

  /// - Returns: what went wrong, if anything did.
  func setLaunchesAtLogin(_ enable: Bool) -> String? {
    defer { refresh() }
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
