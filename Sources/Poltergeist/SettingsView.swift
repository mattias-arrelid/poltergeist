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
  /// The gestures whose options are expanded.
  var expanded: Set<GestureRow.ID> = []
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

struct SettingsView: View {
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
    // A starting size and a floor; the window is resizable and the form
    // scrolls, so nothing depends on these exact numbers.
    .frame(minWidth: 520, idealWidth: 600, minHeight: 360, idealHeight: 640)
    .confirmationDialog(
      "Delete this gesture?", isPresented: isPresented(\.pendingDeletion),
      presenting: state.pendingDeletion
    ) { id in
      Button("Delete", role: .destructive) { delete(id) }
    } message: { id in
      Text(settings.rows.first { $0.id == id }?.gesture.title ?? "")
    }
    .confirmationDialog(
      "Replace all gestures with the two default ones?", isPresented: $state.isConfirmingRestore
    ) {
      Button("Restore Defaults", role: .destructive) {
        state.expanded = []
        settings.resetGestures()
      }
    } message: {
      Text("Your gestures and their commands will be deleted.")
    }
  }

  /// Presents a dialog for as long as an optional has a value.
  private func isPresented<Value>(
    _ keyPath: ReferenceWritableKeyPath<SettingsViewState, Value?>
  ) -> Binding<Bool> {
    Binding(
      get: { state[keyPath: keyPath] != nil },
      set: { if !$0 { state[keyPath: keyPath] = nil } })
  }

  private func delete(_ id: GestureRow.ID) {
    state.expanded.remove(id)
    state.flashing.remove(id)
    settings.rows.removeAll { $0.id == id }
  }

  /// A binding to the row with that identity, wherever it is in the list by
  /// now. It tolerates the row being gone: SwiftUI can still read a row's
  /// bindings while the row is being removed, and then gets it as it was.
  private func binding(to row: GestureRow) -> Binding<GestureRow> {
    Binding(
      get: { settings.rows.first { $0.id == row.id } ?? row },
      set: { newValue in
        guard let index = settings.rows.firstIndex(where: { $0.id == row.id }) else { return }
        settings.rows[index] = newValue
      })
  }

  /// The other enabled gestures that have the same keys as that one.
  private func clashes(with id: GestureRow.ID) -> Set<GestureRow.ID> {
    guard let index = settings.rows.firstIndex(where: { $0.id == id }) else { return [] }
    let others = WindowGesture.conflicts(in: settings.gestures)[index] ?? []
    return Set(others.map { settings.rows[$0].id })
  }

  /// Which build this is, for bug reports. Click to copy.
  private var versionFooter: some View {
    HStack {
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
      .font(.system(.caption, design: .monospaced))
      .foregroundStyle(.secondary)
      .help("Copy the version")
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 8)
  }

  /// A system grouped form, laid out entirely by the system.
  ///
  /// The one rule that keeps it that way: a row never changes height. What
  /// appears and disappears — a gesture's editor, a warning — is its own row,
  /// so the form adds and removes rows and flows the rest. (An editor that
  /// grew *inside* its gesture's row drew over the row below.)
  private var form: some View {
    Form {
      Section {
        permissionRow
        // Its own row, there only while it is needed: for when Poltergeist
        // is not in the list, and asking macOS does not put it there. Once
        // it is listed, switched off, the switch is all there is to it.
        if !status.isGranted, status.isListed != true,
          let application = Permission.applicationURL
        {
          dragIntoSettingsRow(application)
        }
      } footer: {
        Text(Permission.pane.explanation)
      }
      Section {
        Toggle(
          "Temporarily disable all gestures",
          isOn: Binding(get: { !settings.enabled }, set: { settings.enabled = !$0 }))
        Toggle("Show menu bar icon", isOn: $settings.showMenuBarIcon)
        Toggle("Show in Dock and ⌘-Tab while a window is open", isOn: $settings.showInDock)
        Toggle(
          "Launch at login",
          isOn: Binding(
            get: { status.launchesAtLogin },
            set: { state.launchAtLoginError = status.setLaunchesAtLogin($0) }))
        if let error = state.launchAtLoginError {
          Text(error).font(.caption).foregroundStyle(.red)
        }
      } footer: {
        if !settings.showMenuBarIcon {
          Text("With the icon hidden, open Poltergeist again to show this window.")
        }
      }

      let conflicts = WindowGesture.conflicts(in: settings.gestures)
      // A row is the gesture with that identity, not the one at that place:
      // what the window knows about a row (expanded, the field being typed
      // in) stays with its gesture when others are added, removed or
      // rewritten from outside. The place only says what it clashes with.
      ForEach(Array(settings.rows.enumerated()), id: \.element.id) { index, row in
        GestureSection(
          row: binding(to: row),
          heading: index == 0 ? "Gestures" : nil,
          clashesWith: (conflicts[index] ?? []).map { settings.gestures[$0].title },
          isNativeDragOn: status.systemDrag.isOn,
          isFlashing: state.flashing.contains(row.id),
          onKeysChanged: {
            // Point at the gestures that already had these keys.
            state.flash(clashes(with: row.id))
          },
          onSetNativeDrag: { status.setSystemDrag($0) },
          isExpanded: Binding(
            get: { state.expanded.contains(row.id) },
            set: { expanded in
              if expanded {
                state.expanded.insert(row.id)
              } else {
                state.expanded.remove(row.id)
              }
            }),
          onDelete: {
            // Nothing to lose in a gesture without commands; ask otherwise.
            let gesture = settings.rows.first { $0.id == row.id }?.gesture ?? row.gesture
            if gesture.commands.contains(where: { !$0.command.isEmpty }) {
              state.pendingDeletion = row.id
            } else {
              delete(row.id)
            }
          }
        )
      }

      Section {
        HStack {
          Button("Add Gesture") {
            let row = GestureRow(gesture: WindowGesture(operation: .move, modifiers: []))
            settings.rows.append(row)
            state.expanded.insert(row.id)
          }
          Button("Restore Defaults…") { state.isConfirmingRestore = true }
          Spacer()
          Button("Inspector…", action: showInspector)
        }
      } header: {
        if settings.rows.isEmpty { Text("Gestures") }
      } footer: {
        VStack(alignment: .leading, spacing: 6) {
          if settings.invalidGestureCount > 0 {
            Text(
              "\(settings.invalidGestureCount) gesture(s) in preferences are invalid. They are ignored, and kept in preferences for you to correct."
            )
            .foregroundStyle(.red)
          }
          Text(
            "Hold a gesture's keys and move the pointer — no click — to move or resize the window under it. "
              + "You can have several gestures for the same action, each with its own keys, "
              + "options and commands: one that resizes freely and one that keeps the aspect ratio, say."
          )
          // Selectable, so the notification's name can be copied.
          Text(
            "Every gesture announces its begin and end, whether or not it has commands: "
              + "Poltergeist posts the distributed notification \(GestureEvent.notificationName) "
              + "with the window and the gesture's keys, so your own apps can listen and react. "
              + "A gesture's commands are the built-in shortcut for the same thing — they run at "
              + "the same two moments, right after the notification is posted."
          )
          .textSelection(.enabled)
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
      if status.isGranted {
        Label("Permission granted", systemImage: "checkmark.circle.fill")
          .foregroundStyle(.green)
      } else {
        Label("Permission needed", systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.orange)
      }
    }
  }

  /// The app's icon, to be dragged into the list in System Settings. It is
  /// dragged as the app itself, a file URL, which the list takes as + does.
  ///
  /// The icon is the label's own icon, so the system centres the text on it;
  /// as the content of a labelled row, the label sat at the icon's top.
  private func dragIntoSettingsRow(_ application: URL) -> some View {
    Label {
      Text(Permission.pane.dragInstruction)
    } icon: {
      Image(nsImage: NSWorkspace.shared.icon(forFile: application.path))
        .onDrag { NSItemProvider(object: application as NSURL) }
        .help(Permission.pane.dragHint)
        .accessibilityLabel("Poltergeist")
        .accessibilityHint(Permission.pane.dragHint)
    }
  }
}
