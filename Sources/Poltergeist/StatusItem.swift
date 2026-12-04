import AppKit
import Observation

/// The menu bar icon.
///
/// AppKit rather than SwiftUI's `MenuBarExtra`: that always opens its menu, and
/// we want ⌥-click to switch gestures on and off without opening anything.
///
/// The menu is attached through the status item's `menu` property, so macOS
/// opens and tracks it itself: the simplest path, with nothing of ours in the
/// way of the menu's tracking. The ⌥-click is caught before the menu gets it.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
  private let settings: AppSettings
  private let inspector: InspectorState
  private let status: SystemStatus
  private let showSettings: () -> Void
  private let showInspector: () -> Void
  /// Called with `true` when the menu opens and `false` when it has closed.
  private let menuVisibilityChanged: (Bool) -> Void
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  private let menu = NSMenu()
  private var enabledItem: NSMenuItem?
  private var inspectorItem: NSMenuItem?
  /// First in the menu while the permission is missing, with its separator.
  private var permissionItems: [NSMenuItem] = []
  private var visibilityObservation: NSKeyValueObservation?
  private var clickMonitor: Any?

  init(
    settings: AppSettings, inspector: InspectorState, status: SystemStatus,
    showSettings: @escaping () -> Void,
    showInspector: @escaping () -> Void, menuVisibilityChanged: @escaping (Bool) -> Void
  ) {
    self.settings = settings
    self.inspector = inspector
    self.status = status
    self.showSettings = showSettings
    self.showInspector = showInspector
    self.menuVisibilityChanged = menuVisibilityChanged
    super.init()

    // Lets the user drag the icon off the menu bar with ⌘; we then remember
    // that as "Show menu bar icon" being off.
    item.behavior = .removalAllowed
    item.autosaveName = "com.arrelid.poltergeist.status"
    buildMenu()
    item.menu = menu
    // Sees mouse-downs before they are delivered; returning nil swallows one.
    clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) {
      [weak self] event in
      let swallow = MainActor.assumeIsolated { self?.interceptsClick(event) ?? false }
      return swallow ? nil : event
    }
    visibilityObservation = item.observe(\.isVisible, options: [.new]) { [weak self] _, change in
      guard let visible = change.newValue else { return }
      Task { @MainActor in
        guard let self, self.settings.showMenuBarIcon != visible else { return }
        self.settings.showMenuBarIcon = visible
      }
    }
    update()
    observeSettings()
  }

  // MARK: Clicks

  /// Whether ⌥ is physically down right now.
  ///
  /// Asked of the system's own key state, and of nothing else. AppKit's
  /// `NSEvent.modifierFlags` is only as fresh as the last event this app was
  /// sent — and a menu bar app is sent very few, so it still reported ⌥ as
  /// held on the click *after* an ⌥-click. Combining sources with "or" made
  /// that stale answer win.
  private func isOptionHeld() -> Bool {
    CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
  }

  /// ⌥-click on the icon: toggle gestures and keep the click from the menu.
  private func interceptsClick(_ event: NSEvent) -> Bool {
    guard let window = item.button?.window, event.window === window else { return false }
    guard isOptionHeld() else { return false }
    settings.enabled.toggle()
    return true
  }

  /// Safety net, should an ⌥-click ever reach the menu without passing the
  /// monitor above: close the menu again at once and toggle.
  func menuWillOpen(_ menu: NSMenu) {
    menuVisibilityChanged(true)
    guard isOptionHeld() else { return }
    settings.enabled.toggle()
    // Cancelling only works once tracking has begun; that is the next turn of
    // the run loop, which is in event-tracking mode by then.
    RunLoop.main.perform(inModes: [.eventTracking, .common]) { [weak self] in
      MainActor.assumeIsolated { self?.menu.cancelTrackingWithoutAnimation() }
    }
  }

  // MARK: Menu

  private func buildMenu() {
    menu.delegate = self
    let permission = NSMenuItem(
      title: "Permission Needed — Open Settings…", action: #selector(openSettings),
      keyEquivalent: "")
    permission.target = self
    permissionItems = [permission, .separator()]
    permissionItems.forEach(menu.addItem)
    let enabled = NSMenuItem(
      title: "Temporarily Disable Gestures", action: #selector(toggleEnabled), keyEquivalent: "")
    enabled.target = self
    enabledItem = enabled
    menu.addItem(enabled)
    menu.addItem(.separator())
    let settingsItem = NSMenuItem(
      title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
    settingsItem.target = self
    menu.addItem(settingsItem)
    let inspectorItem = NSMenuItem(
      title: "Inspector…", action: #selector(openInspector), keyEquivalent: "")
    inspectorItem.target = self
    self.inspectorItem = inspectorItem
    menu.addItem(inspectorItem)
    menu.addItem(.separator())
    let quit = NSMenuItem(
      title: "Quit Poltergeist", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    menu.addItem(quit)
  }

  func menuDidClose(_ menu: NSMenu) {
    menuVisibilityChanged(false)
  }

  func menuNeedsUpdate(_ menu: NSMenu) {
    for item in permissionItems { item.isHidden = status.isGranted }
    enabledItem?.state = settings.enabled ? .off : .on
    // The way to what the icon is warning about.
    let errors = inspector.unseenErrors
    inspectorItem?.title =
      switch errors {
      case 0: "Inspector…"
      case 1: "Inspector — 1 new error…"
      default: "Inspector — \(errors) new errors…"
      }
  }

  @objc private func toggleEnabled() { settings.enabled.toggle() }
  @objc private func openSettings() { showSettings() }
  @objc private func openInspector() { showInspector() }

  // MARK: State

  /// Reflects the state in the icon: dimmed while gestures are off, and with
  /// a warning sign while the permission is missing or the inspector holds
  /// errors nobody has looked at. Dimming is the button's, the sign the
  /// image's.
  private func update() {
    if item.isVisible != settings.showMenuBarIcon { item.isVisible = settings.showMenuBarIcon }
    let needsPermission = !status.isGranted
    let hasErrors = inspector.unseenErrors > 0
    item.button?.image = Self.icon(
      warning: needsPermission ? "permission needed" : hasErrors ? "new errors" : nil)
    item.button?.appearsDisabled = !settings.enabled
    item.button?.toolTip =
      (settings.enabled ? "Poltergeist" : "Poltergeist — gestures are disabled")
      + "\n⌥-click to \(settings.enabled ? "disable" : "enable") gestures"
      + (needsPermission ? "\nPermission needed — see Settings" : "")
      + (hasErrors ? "\nNew errors — see the inspector" : "")
  }

  /// The menu bar icon: the window symbol, with a warning sign over its
  /// corner when there is a `warning`, which VoiceOver reads with the name.
  /// The system has no such symbol, so the two are drawn together here. A
  /// template image, so the menu bar colours it.
  static func icon(warning: String?) -> NSImage? {
    let description = warning.map { "Poltergeist — \($0)" } ?? "Poltergeist"
    let window = NSImage(
      systemSymbolName: "macwindow.on.rectangle", accessibilityDescription: description)
    guard warning != nil else { return window }
    // The window is drawn at the size it has without the sign, so it does not
    // change when the sign comes and goes.
    guard
      let window,
      let sign = NSImage(
        systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 8, weight: .bold))
    else { return window }

    // The sign sits in the bottom-right corner. The image keeps the window
    // symbol's size, so the window stays where it is in the menu bar.
    let size = window.size
    let icon = NSImage(size: size, flipped: false) { _ in
      window.draw(in: CGRect(origin: .zero, size: size))
      let place = CGRect(
        origin: CGPoint(x: size.width - sign.size.width, y: 0), size: sign.size)
      // Clear a margin around the sign first: in a single colour it would
      // otherwise run into the lines of the window behind it.
      if let context = NSGraphicsContext.current?.cgContext {
        context.setBlendMode(.clear)
        context.fillEllipse(in: place.insetBy(dx: -1.5, dy: -1.5))
        context.setBlendMode(.normal)
      }
      sign.draw(in: place)
      return true
    }
    icon.isTemplate = true
    icon.accessibilityDescription = description
    return icon
  }

  /// Updates the icon after every change to what it shows, for as long as
  /// the app runs.
  private func observeSettings() {
    let changes = Observations { [settings, inspector, status] in
      (settings.enabled, settings.showMenuBarIcon, inspector.unseenErrors, status.isGranted)
    }
    Task { [weak self] in
      for await _ in changes {
        guard let self else { return }
        self.update()
      }
    }
  }
}
