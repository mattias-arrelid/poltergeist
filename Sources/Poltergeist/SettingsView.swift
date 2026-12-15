import AppKit
import PoltergeistCore
import SwiftUI

/// View state for the settings window.
///
/// This lives in an `@Observable` class rather than `@State` properties
/// because `@State` is a macro in the macOS 27 SDK, and its compiler plugin
/// ships only with Xcode, and the project also builds with the Command Line
/// Tools alone.
@MainActor
@Observable
final class SettingsViewState {
  var launchAtLoginError: String?
  /// Briefly true after the version was copied, to confirm the click.
  var didCopyVersion = false
  /// The gesture the user asked to delete, until they confirm or cancel.
  var pendingDeletion: GestureRow.ID?
  var isConfirmingRestore = false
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
  /// The gestures being highlighted to draw the eye to them.
  var flashing: Set<GestureRow.ID> = []
  @ObservationIgnored private var flashGeneration = 0

  /// Blinks the given rows for a moment: "this is the one you now clash with".
  func flash(_ rows: Set<GestureRow.ID>) {
    guard !rows.isEmpty else { return }
    flashGeneration += 1
    let generation = flashGeneration
    flashing = []
    withAnimation(.easeInOut(duration: 0.22).repeatCount(5, autoreverses: true)) {
      flashing = rows
    }
    Task {
      try? await Task.sleep(for: .seconds(1.6))
      guard generation == flashGeneration else { return }
      withAnimation(.easeOut(duration: 0.4)) { flashing = [] }
    }
  }

  /// Whether macOS has been asked for the permission during this launch.
  var hasRequestedAccess = false

  /// What the permission button does next; its title follows from this.
  func permissionStep(isGranted: Bool, isListed: Bool?) -> PermissionStep {
    PermissionStep.next(
      isGranted: isGranted, isListed: isListed, hasAsked: hasRequestedAccess,
      pane: Permission.pane)
  }

  func perform(_ step: PermissionStep) {
    if step != .openSettings { hasRequestedAccess = true }
    Permission.perform(step)
  }
}

/// Settings' first tab: the permission, how Poltergeist shows itself, and
/// the way to the inspector.
struct GeneralSettingsView: View {
  @Bindable var settings: AppSettings
  @Bindable var state: SettingsViewState
  let status: SystemStatus
  let showInspector: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      form
      // The form scrolls; the line shows where it ends and the footer begins.
      Divider()
      versionFooter
    }
    .frame(
      minWidth: SettingsSize.minWidth, idealWidth: SettingsSize.idealWidth,
      minHeight: SettingsSize.minHeight, idealHeight: SettingsSize.idealHeight)
  }

  /// Quitting, which with the menu bar icon hidden has no other button; and
  /// which build this is, for bug reports (click to copy).
  private var versionFooter: some View {
    HStack {
      // Through the normal path: a gesture in progress still gets its end.
      Button("Quit Poltergeist") { NSApp.terminate(nil) }
      Spacer()
      Button {
        Pasteboard.copy("Poltergeist \(BuildInfo.summary)")
        state.didCopyVersion = true
        Task {
          try? await Task.sleep(for: .seconds(1.5))
          state.didCopyVersion = false
        }
      } label: {
        Label(
          state.didCopyVersion ? "Copied" : "Poltergeist \(BuildInfo.summary)",
          systemImage: state.didCopyVersion ? "checkmark" : "doc.on.doc")
      }
      .buttonStyle(.borderless)
      .font(.system(.subheadline, design: .monospaced))
      .foregroundStyle(.secondary)
      .help("Copy the version")
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 8)
  }

  /// A system grouped form, laid out entirely by the system.
  private var form: some View {
    Form {
      Section {
        permissionRow
        // Its own row, there only while the permission is missing.
        if !status.isGranted {
          Text(
            Permission.pane.missingExplanation(
              for: state.permissionStep(isGranted: false, isListed: status.isListed)))
        }
        if status.grant == .chosenApps {
          Text(PermissionText.chosenAppsExplanation)
        }
        // Its own row, there only while a gesture was refused on an app that
        // is not one of the chosen ones (macOS 27.3).
        if status.grant == .chosenApps, let app = status.refusedApp {
          refusedAppRow(app)
        }
      } footer: {
        Text(Permission.pane.explanation)
      }
      Section {
        Toggle(
          "Temporarily disable all gestures",
          isOn: Binding(get: { !settings.enabled }, set: { settings.enabled = !$0 }))
        // Each says what it means whatever it is set to, and together they
        // hold for every combination: the Dock icon is there only while a
        // window is open, so the menu bar icon is the one way in that stays.
        Toggle(isOn: $settings.showMenuBarIcon) {
          Text("Show menu bar icon")
          Text(
            "Without it, nothing shows that Poltergeist is running once its windows are "
              + "closed: open Poltergeist again to bring this window back.")
        }
        Toggle(isOn: $settings.showInDock) {
          Text("Show in Dock while a window is open")
          Text(
            "Also in the app switcher, ⌘-Tab. Turning this off takes effect once every Poltergeist window is closed."
          )
        }
        Toggle(
          "Launch at login",
          isOn: Binding(
            get: { status.launchesAtLogin },
            set: { state.launchAtLoginError = status.setLaunchesAtLogin($0) }))
        if let error = state.launchAtLoginError {
          Text(error).font(.subheadline).foregroundStyle(.red)
        }
      }

      // For when a gesture does not do what you expect.
      Section {
        DescribedRow(
          "Inspector",
          description:
            "The keys held, the window under the pointer, the gesture in progress, and a log "
            + "of signals, commands and errors."
        ) {
          Button("Open Inspector", action: showInspector)
        }
      }
    }
    .formStyle(.grouped)
  }

  private var permissionRow: some View {
    // A labelled row: the system places the label and the button.
    LabeledContent {
      // Always present: the row keeps its height, and once access is granted
      // it stays a shortcut to the right place in System Settings.
      let step = state.permissionStep(isGranted: status.isGranted, isListed: status.isListed)
      Button(step == .ask ? "Request Access…" : "Open System Settings") {
        state.perform(step)
      }
    } label: {
      switch status.grant {
      case .all:
        Label(
          "You have granted Poltergeist access to control all apps",
          systemImage: "checkmark.circle.fill"
        )
        .foregroundStyle(.green)
      case .chosenApps:
        Label(
          "You have granted Poltergeist access to control select apps only",
          systemImage: "exclamationmark.triangle.fill"
        )
        .foregroundStyle(.orange)
      case .none:
        // Red, as in the inspector: nothing works without it. Orange is for
        // select apps only, where some things do.
        Label("Permission needed", systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.red)
      }
    }
  }

  /// A gesture was refused on `app`: Poltergeist may control chosen apps
  /// only, and this is not one of them. The row says where to add it; the
  /// permission row's button opens the pane. No button of its own: macOS
  /// has been asked already, at the refusal, and shows nothing for an app not
  /// chosen (docs/permissions.md).
  private func refusedAppRow(_ app: RefusedApp) -> some View {
    Label {
      Text(PermissionText.refusedAppExplanation(app.name))
    } icon: {
      if let url = app.url {
        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
      }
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
  static let minWidth: CGFloat = 760
  static let idealWidth: CGFloat = 880
  static let minHeight: CGFloat = 480
  static let idealHeight: CGFloat = 680
}
