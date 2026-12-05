import AppKit
import Observation

/// Decides whether the app shows up in the Dock and the ⌘-Tab switcher.
///
/// Poltergeist is a menu bar agent and normally appears in neither. With the
/// "Show in Dock" setting on, it becomes a regular app for as long as one of
/// its windows is open — so the window can be found again with ⌘-Tab — and
/// goes back to being an agent when the last one closes.
@MainActor
final class DockPresence {
  private let settings: AppSettings
  private var windowsAreOpen = false

  init(settings: AppSettings) {
    self.settings = settings
    observeSettings()
  }

  /// Call when the first window is about to be shown, and when the last one
  /// closes.
  func setWindowsOpen(_ isOpen: Bool) {
    windowsAreOpen = isOpen
    apply()
  }

  private func apply() {
    let policy: NSApplication.ActivationPolicy =
      settings.showInDock && windowsAreOpen ? .regular : .accessory
    guard NSApp.activationPolicy() != policy else { return }
    // Becoming an agent deactivates the app, and its windows drop behind the
    // app before it: switched off in an open window, the setting would send
    // that window away (and bringing it back makes it blink). So it takes
    // effect when the last window closes.
    if policy == .accessory && windowsAreOpen { return }
    trace("showing in the Dock and app switcher: \(policy == .regular)")
    NSApp.setActivationPolicy(policy)
    // A freshly "regular" app has no menu bar until it is activated again.
    if policy == .regular { NSApp.activate() }
  }

  /// Applies every change of the setting, for as long as the app runs.
  private func observeSettings() {
    let changes = Observations { [settings] in settings.showInDock }
    Task { [weak self] in
      for await _ in changes {
        guard let self else { return }
        self.apply()
      }
    }
  }
}
