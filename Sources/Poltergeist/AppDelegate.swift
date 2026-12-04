import AppKit

/// The app's long-lived objects.
@MainActor
enum Services {
  static let settings = AppSettings()
  static let status = SystemStatus()
  static let inspectorState = InspectorState()
  static let gestures = GestureController(settings: settings, inspector: inspectorState)
  static let dockPresence = DockPresence(settings: settings)

  static let inspectorWindow = HostedWindow(
    title: "Poltergeist Inspector", frameName: "Inspector", isFloating: true,
    content: {
      InspectorView(
        state: inspectorState, status: status,
        settingsReport: { SettingsReport.text(for: settings) })
    },
    onVisibilityChange: { isOpen in
      inspectorState.setVisible(isOpen)
      gestures.setInspecting(isOpen)
      window("inspector", isOpen: isOpen)
    })

  static let settingsWindow = HostedWindow(
    title: "Poltergeist Settings", frameName: "Settings",
    content: {
      SettingsView(
        settings: settings, state: SettingsViewState(), status: status,
        showInspector: { inspectorWindow.show() })
    },
    onVisibilityChange: { window("settings", isOpen: $0) })

  static let statusItem = StatusItemController(
    settings: settings,
    inspector: inspectorState,
    status: status,
    showSettings: { settingsWindow.show() },
    showInspector: { inspectorWindow.show() },
    menuVisibilityChanged: { gestures.setSuspended($0) })

  private static func window(_ name: String, isOpen: Bool) {
    status.window(isOpen: isOpen)
    dockPresence.window(name, isOpen: isOpen)
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var terminationSources: [any DispatchSourceSignal] = []

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.mainMenu = MainMenu.make(
      showSettings: #selector(showSettings), showInspector: #selector(showInspector), target: self)
    Services.inspectorState.collectErrors()
    Services.gestures.start()
    _ = Services.statusItem
    // No permission prompt here: the settings window explains what is needed
    // and has the button that leads to it.
    if !Permission.isGranted {
      Services.settingsWindow.show()
    }
    // Route `kill` / `pkill` through the normal quit path, so a gesture in
    // progress still gets its end signal.
    for number in [SIGTERM, SIGINT] {
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
      source.setEventHandler { NSApp.terminate(nil) }
      source.resume()
      terminationSources.append(source)
    }
  }

  @objc private func showSettings() { Services.settingsWindow.show() }
  @objc private func showInspector() { Services.inspectorWindow.show() }

  func applicationWillTerminate(_ notification: Notification) {
    Services.gestures.stop(waitingForEnd: true)
  }

  /// Opening the app while it is already running shows the settings window —
  /// the way back in when the menu bar icon is hidden.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    Services.settingsWindow.show()
    return false
  }
}
