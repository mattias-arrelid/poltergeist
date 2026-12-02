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
  private var openWindows: Set<String> = []

  init(settings: AppSettings) {
    self.settings = settings
    observeSettings()
  }

  /// Call when a window is about to be shown, and when it closes.
  func window(_ identifier: String, isOpen: Bool) {
    if isOpen {
      openWindows.insert(identifier)
    } else {
      openWindows.remove(identifier)
    }
    apply()
  }

  private func apply() {
    let policy: NSApplication.ActivationPolicy =
      settings.showInDock && !openWindows.isEmpty ? .regular : .accessory
    guard NSApp.activationPolicy() != policy else { return }
    trace("showing in the Dock and app switcher: \(policy == .regular)")
    NSApp.setActivationPolicy(policy)
    // A freshly "regular" app has no menu bar until it is activated again.
    if policy == .regular { NSApp.activate() }
  }

  /// Observation fires once per registration, so re-register after each change.
  private func observeSettings() {
    withObservationTracking {
      _ = settings.showInDock
    } onChange: { [weak self] in
      Task { @MainActor in
        self?.apply()
        self?.observeSettings()
      }
    }
  }
}
