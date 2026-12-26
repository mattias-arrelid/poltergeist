import AppKit
import PoltergeistCore

/// The app's long-lived objects.
@MainActor
enum Services {
  static let settings = AppSettings()
  static let status = SystemStatus()
  static let inspectorState = InspectorState()
  static let gestures = GestureController(
    settings: settings, inspector: inspectorState,
    offerToAllow: { offerToAllow($0) })
  static let dockPresence = DockPresence(settings: settings)

  static let inspectorWindow = HostedWindow(
    title: "Poltergeist Inspector", frameName: "Inspector", isFloating: true,
    minimumSize: InspectorView.minimumSize, idealSize: InspectorView.idealSize,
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

  static let settingsState = SettingsViewState()
  static let settingsWindow: HostedWindow = HostedWindow(
    frameName: "Settings",
    tabs: [
      .init(SettingsTab.general, systemImage: "gearshape") {
        GeneralSettingsView(
          settings: settings, state: settingsState, status: status,
          showInspector: { inspectorWindow.show() })
      },
      .init(SettingsTab.gestures, systemImage: "macwindow.on.rectangle") {
        GestureSettingsView(
          settings: settings, state: settingsState, status: status)
      },
    ],
    minimumSize: SettingsSize.minimum, idealSize: SettingsSize.ideal,
    onVisibilityChange: { isOpen in
      // Opened: the preview plays from the beginning, not halfway through.
      if isOpen { settingsState.restartPreview() }
      window("settings", isOpen: isOpen)
    })

  private static let notice = Notice()

  /// A gesture was refused on an application Poltergeist may not control:
  /// macOS is asked, which for an app set to Ask First shows its own prompt.
  /// The first refusal also says so on screen; at the second, settings opens
  /// at the permission, saying how to allow it (`ChosenAppsOffer`).
  static func offerToAllow(_ step: ChosenAppsOffer.Step) {
    switch step {
    case .ask(let bundleIdentifier):
      Permission.askToControl(bundleIdentifier)
    case .askAndNotify(let bundleIdentifier):
      Permission.askToControl(bundleIdentifier)
      notice.show(PermissionText.refusedNotice(RefusedApp(bundleIdentifier: bundleIdentifier).name))
    case .askAndOffer(let bundleIdentifier):
      Permission.askToControl(bundleIdentifier)
      notice.hide()
      status.refused(bundleIdentifier)
      settingsWindow.show(tab: SettingsTab.general)
    }
  }

  /// Opens settings; at the permission while it is missing.
  static func showSettings() {
    settingsWindow.show(tab: status.isGranted ? nil : SettingsTab.general)
  }

  static let statusItem = StatusItemController(
    settings: settings,
    inspector: inspectorState,
    status: status,
    showSettings: { showSettings() },
    showInspector: { inspectorWindow.show() },
    menuVisibilityChanged: { gestures.setSuspended($0) })

  /// The app's windows that are open, by name.
  private static var openWindows: Set<String> = []

  /// Call when a window is about to be shown, and when it closes.
  private static func window(_ name: String, isOpen: Bool) {
    let wereOpen = !openWindows.isEmpty
    if isOpen { openWindows.insert(name) } else { openWindows.remove(name) }
    let areOpen = !openWindows.isEmpty
    guard areOpen != wereOpen else { return }
    status.setWindowsOpen(areOpen)
    dockPresence.setWindowsOpen(areOpen)
  }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
  private var terminationSources: [any DispatchSourceSignal] = []

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.mainMenu = MainMenu.make(
      showSettings: #selector(showSettings), showInspector: #selector(showInspector), target: self)
    Services.inspectorState.collectErrors()
    AXWindow.limitMessaging()
    Services.gestures.start()
    _ = Services.statusItem
    // No permission prompt here: the settings window explains what is needed
    // and has the button that leads to it.
    if !Services.status.isGranted {
      Services.showSettings()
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

  @objc private func showSettings() { Services.showSettings() }
  @objc private func showInspector() { Services.inspectorWindow.show() }

  func applicationWillTerminate(_ notification: Notification) {
    Services.gestures.stop(waitingForEnd: true)
  }

  /// Opening the app while it is already running shows the settings window —
  /// the way back in when the menu bar icon is hidden.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
    Services.showSettings()
    return false
  }
}
