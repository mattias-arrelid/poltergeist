import AppKit
import PoltergeistCore

/// View state for the settings window: what the views show that is not a
/// preference.
@MainActor
@Observable
final class SettingsViewState {
  var launchAtLoginError: String?
  /// The gesture shown in the editor, by identity.
  var selection: GestureRow.ID? {
    didSet {
      if selection != oldValue { restartPreview() }
    }
  }
  /// When the preview came into view: the gesture selected, switched on,
  /// or the window or tab opened. It plays from there.
  private(set) var previewSince = Date.distantPast

  func restartPreview() { previewSince = now() }
  /// The time, replaceable in tests.
  @ObservationIgnored var now: () -> Date = { Date() }

  /// A gesture switched on plays its preview from the beginning, not from
  /// wherever the loop would have been had it been playing all along.
  func gestureSwitched(_ id: GestureRow.ID, on isOn: Bool) {
    if isOn && id == selection { restartPreview() }
  }

  /// The first gesture, when none is selected yet: the window opens on one.
  func selectFirstIfNone(of rows: [GestureRow]) {
    if selection == nil { selection = rows.first?.id }
  }

  /// After the list changed: a selected gesture that is gone (deleted with
  /// `defaults write`, say) hands the selection to the first. Nothing
  /// selected stays so; the user chose it.
  func keepSelection(in rows: [GestureRow]) {
    guard let selection, !rows.contains(where: { $0.id == selection }) else { return }
    self.selection = rows.first?.id
  }

  /// Whom the selection goes to when that gesture is deleted: the one after
  /// it, or else the one before, as in any list.
  static func selection(
    afterDeleting id: GestureRow.ID, from rows: [GestureRow]
  ) -> GestureRow.ID? {
    guard let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
    if index + 1 < rows.count { return rows[index + 1].id }
    return index > 0 ? rows[index - 1].id : nil
  }
  /// The gestures being highlighted to draw the eye to them, and how many
  /// times that was asked for: asked again, they blink again.
  var flashing: Set<GestureRow.ID> = []
  private(set) var flashCount = 0
  /// How long a highlight is there (`GestureListCell` plays it).
  static let flashDuration: TimeInterval = 2

  /// Blinks the given rows for a moment: "this is the one you now clash with".
  func flash(_ rows: Set<GestureRow.ID>) {
    guard !rows.isEmpty else { return }
    flashCount += 1
    let count = flashCount
    flashing = rows
    Task {
      try? await Task.sleep(for: .seconds(Self.flashDuration))
      guard count == flashCount else { return }
      flashing = []
    }
  }
}

/// Settings' first tab: the permission, how Poltergeist shows itself, and
/// the way to the inspector.
final class GeneralSettingsView: VStack {
  convenience init(
    settings: AppSettings, state: SettingsViewState, status: SystemStatus,
    showInspector: @escaping @MainActor () -> Void
  ) {
    self.init(spacing: 0) {
      Form {
        Section(permission: status)

        Section {
          Row(
            "Temporarily disable all gestures",
            isOn: Bound(get: { !settings.enabled }, set: { settings.enabled = !$0 }))
          // Each says what it means whatever it is set to, and together they
          // hold for every combination: the Dock icon is there only while a
          // window is open, so the menu bar icon is the one way in that stays.
          Row(
            "Show menu bar icon",
            description: "Without it, nothing shows that Poltergeist is running once its "
              + "windows are closed: open Poltergeist again to bring this window back.",
            isOn: Bound(
              get: { settings.showMenuBarIcon }, set: { settings.showMenuBarIcon = $0 }))
          Row(
            "Show in Dock while a window is open",
            description: "Also in the app switcher, ⌘-Tab. Turning this off takes effect once "
              + "every Poltergeist window is closed.",
            isOn: Bound(get: { settings.showInDock }, set: { settings.showInDock = $0 }))
          Row(
            "Launch at login",
            isOn: Bound(
              get: { status.launchesAtLogin },
              set: { state.launchAtLoginError = status.setLaunchesAtLogin($0) }))
          // Its own row, there only when that went wrong.
          Row(
            Label(style: .description, colour: .systemRed) { state.launchAtLoginError ?? "" }
          ).visible { state.launchAtLoginError != nil }
        }

        // For when a gesture does not do what you expect.
        Section {
          Row(
            "Inspector",
            description: "The keys held, the window under the pointer, the gesture in "
              + "progress, and a log of signals, commands and errors.",
            control: Button("Open Inspector", action: showInspector))
        }
      }
      // The form scrolls; the line shows where it ends and the footer begins.
      Divider()
      // Quitting, which with the menu bar icon hidden has no other button;
      // and which build this is, for bug reports (click to copy).
      HStack(insets: .init(horizontal: 20, vertical: 8)) {
        // Through the normal path: a gesture in progress still gets its end.
        Button("Quit Poltergeist") { NSApp.terminate(nil) }
        Spacer()
        VersionButton()
      }
    }
  }
}

extension Row {
  /// A switch with its title, and a description where it needs one.
  convenience init(_ title: String, description: String? = nil, isOn: Bound<Bool>) {
    self.init(title, description: description, control: Switch(title, isOn))
  }
}

/// The permission, at the top of Settings: how far it goes, the button that
/// leads to it in System Settings, and what to do where something is
/// missing.
extension Section {
  convenience init(permission status: SystemStatus) {
    let granted = SymbolLabel(frame: .zero).observe { label in
      switch status.grant {
      case .all:
        label.show(
          "You have granted Poltergeist access to control all apps",
          symbol: "checkmark.circle.fill", colour: .systemGreen)
      case .chosenApps:
        label.show(
          "You have granted Poltergeist access to control select apps only",
          symbol: "exclamationmark.triangle.fill", colour: .systemOrange)
      case .none:
        // Red, as in the inspector: nothing works without it. Orange is for
        // select apps only, where some things do.
        label.show(
          "Permission needed", symbol: "exclamationmark.triangle.fill", colour: .systemRed)
      }
    }
    let icon = NSImageView().fixedWidth().observe { view in
      view.image = status.refusedApp?.url.map { NSWorkspace.shared.icon(forFile: $0.path) }
    }
    self.init(footer: PermissionText.explanation) {
      Row(
        HStack(spacing: 16) {
          granted
          // Always present: the row keeps its height, and once access is
          // granted it stays a shortcut to the right place in System Settings.
          Button("Open System Settings") { status.openPermission() }
        })
      // Its own row, there only while the permission is missing or partial.
      Row(
        Label {
          status.isGranted
            ? PermissionText.chosenAppsExplanation : PermissionText.missingExplanation
        }
      ).visible { status.grant != .all }
      // A gesture was refused on an app that is not one of the chosen ones:
      // the row says where to add it; the row above's button opens the pane.
      // No button of its own: macOS has been asked already, at the refusal,
      // and shows nothing for an app not chosen (docs/permissions.md).
      Row(
        HStack {
          icon
          Label { status.refusedApp.map { PermissionText.refusedAppExplanation($0.name) } ?? "" }
        }
      ).visible { status.grant == .chosenApps && status.refusedApp != nil }
    }
  }
}

/// Which build this is; a click copies it, and says so for a moment.
private final class VersionButton: NSButton {
  private var reverting: Task<Void, Never>?

  convenience init() {
    self.init(frame: .zero)
    isBordered = false
    imagePosition = .imageLeading
    contentTintColor = .secondaryLabelColor
    toolTip = "Copy the version"
    target = self
    action = #selector(copyVersion)
    show(copied: false)
  }

  private func show(copied: Bool) {
    attributedTitle = NSAttributedString(
      string: copied ? "Copied" : "Poltergeist \(BuildInfo.summary)",
      attributes: [
        .font: TextStyle.monospacedDescription.font,
        .foregroundColor: NSColor.secondaryLabelColor,
      ])
    image = NSImage(
      systemSymbolName: copied ? "checkmark" : "doc.on.doc", accessibilityDescription: nil)
  }

  @objc private func copyVersion() {
    Pasteboard.copy("Poltergeist \(BuildInfo.summary)")
    show(copied: true)
    reverting?.cancel()
    reverting = Task { [weak self] in
      try? await Task.sleep(for: .seconds(1.5))
      guard !Task.isCancelled else { return }
      self?.show(copied: false)
    }
  }
}

/// The settings window's tabs, by their labels.
enum SettingsTab {
  static let general = "General"
  static let gestures = "Gestures"
}

/// The settings window's size, the same for both tabs: switching tabs never
/// resizes it. A starting size and a floor; the window is resizable and the
/// forms scroll, so nothing depends on these exact numbers.
enum SettingsSize {
  static let minimum = CGSize(width: 760, height: 480)
  static let ideal = CGSize(width: 880, height: 680)
}
