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
  func permissionStep(isGranted: Bool) -> PermissionStep {
    PermissionStep.next(isGranted: isGranted, hasAsked: hasRequestedAccess, pane: Permission.pane)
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
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("Poltergeist \(BuildInfo.summary)", forType: .string)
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
        // is not in the list, and asking macOS does not put it there.
        if !status.isGranted, let application = Permission.applicationURL {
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
      let step = state.permissionStep(isGranted: status.isGranted)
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

/// One gesture, as a section of the form.
///
/// Its first row is a read-only summary with the on/off switch. Everything
/// else is a separate row that is present or absent: warnings, and the
/// editor's rows while the gesture is expanded. Every editor row is a
/// standard labelled control, so the form aligns labels and controls itself.
private struct GestureSection: View {
  @Binding var row: GestureRow
  /// Shown above the first gesture only.
  let heading: String?
  /// Titles of the other enabled gestures that use the same keys.
  let clashesWith: [String]
  /// Whether macOS's own ⌃⌘ window dragging is turned on.
  let isNativeDragOn: Bool
  let isFlashing: Bool
  /// Called after this gesture's keys, press setting or on/off switch changed.
  let onKeysChanged: () -> Void
  /// Turns the macOS native window dragging setting on or off.
  let onSetNativeDrag: (Bool) -> Void
  @Binding var isExpanded: Bool
  let onDelete: () -> Void

  /// The row's gesture. Everything below reads and edits this.
  private var gesture: WindowGesture {
    get { row.gesture }
    nonmutating set { row.gesture = newValue }
  }

  var body: some View {
    Section {
      summaryRow
        .listRowBackground(isFlashing ? Color.orange.opacity(0.3) : nil)
      warningRows
      // Ordinary form rows, so they get the form's own row height, spacing
      // and separators. (Inside a `DisclosureGroup` the form packs the same
      // rows together with almost no space between them.)
      if isExpanded {
        editorRows
      }
    } header: {
      if let heading { Text(heading) }
    } footer: {
      if isExpanded { Text(caption) }
    }
  }

  // MARK: Summary

  private var summaryRow: some View {
    HStack {
      Button {
        isExpanded.toggle()
      } label: {
        // One symbol, turned — not two symbols of different widths, which
        // nudge the title sideways each time the gesture is opened or closed.
        Image(systemName: "chevron.right")
          .rotationEffect(.degrees(isExpanded ? 90 : 0))
      }
      .buttonStyle(.borderless)
      .help(isExpanded ? "Hide details" : "Edit this gesture")
      // A button that is only a symbol is read out as the symbol's name
      // ("chevron right") unless it is given one of its own.
      .accessibilityLabel(isExpanded ? "Hide details" : "Edit this gesture")

      VStack(alignment: .leading) {
        Text(gesture.title).fontWeight(.medium).accessibilityLabel(gesture.spokenTitle)
        Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
      }
      .opacity(gesture.isEnabled ? 1 : 0.5)
      .frame(maxWidth: .infinity, alignment: .leading)

      Toggle(
        "Enabled",
        isOn: Binding(
          get: { gesture.isEnabled },
          set: {
            gesture.isEnabled = $0
            onKeysChanged()
          })
      )
      .labelsHidden()
      .help("Turn this gesture on or off")

      Button(role: .destructive, action: onDelete) {
        Image(systemName: "trash")
      }
      .buttonStyle(.borderless)
      .help("Delete this gesture")
      .accessibilityLabel("Delete this gesture")
    }
    // Anywhere in the row opens and closes the gesture — around the chevron
    // and between the controls too, not only on the text. The switch and the
    // delete button still take their own clicks. (The row keeps the form's
    // own insets, so it stays aligned with the rows below it.)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .contentShape(Rectangle())
    .onTapGesture { isExpanded.toggle() }
  }

  /// What the gesture does, always in full — defaults included — so every
  /// row reads the same way.
  private var summary: String {
    var parts: [String] = []
    switch gesture.operation {
    case .move:
      parts.append("Moves the window under the pointer")
    case .nativeMove:
      parts.append("macOS moves the window while you drag it")
    case .resize:
      let corner =
        gesture.resizeFromNearestCorner ? "the nearest corner" : "the bottom-right corner"
      parts.append("Resizes from \(corner), \(gesture.resizeMode.phrase)")
    }
    // A macOS built-in move has neither option: macOS decides both.
    if gesture.operation != .nativeMove {
      parts.append(gesture.press.phrase)
      parts.append(gesture.bringsToFront ? "brings to front" : "not brought to front")
    }
    let commands = gesture.commands.filter { !$0.command.isEmpty }.count
    if commands > 0 { parts.append(commands == 1 ? "runs 1 command" : "runs \(commands) commands") }
    return parts.joined(separator: " · ")
  }

  // MARK: Warnings

  /// Each warning is a row of its own, with the button that settles it where
  /// there is one.
  @ViewBuilder private var warningRows: some View {
    if gesture.isEnabled {
      if gesture.modifiers.isEmpty {
        warningLabel("Inactive until you assign at least one key.")
      } else if !clashesWith.isEmpty {
        // The same wording on every gesture involved, whatever their order.
        let others = clashesWith.map { "“\($0)”" }.joined(separator: " and ")
        warningLabel("Same keys as \(others). Only the first of them in the list will fire.")
      }
      if gesture.operation == .nativeMove && !isNativeDragOn {
        LabeledContent {
          Button("Turn On") { onSetNativeDrag(true) }
        } label: {
          warningLabel("Does nothing yet: macOS native window dragging is turned off.")
        }
      }
      // Whatever this gesture does: macOS moves the window on ⌃⌘ + pointer
      // button, and this click-free gesture acts on ⌃⌘ + pointer movement.
      if isNativeDragOn && gesture.usesNativeDragKeys {
        LabeledContent {
          Button("Turn Off") { onSetNativeDrag(false) }
        } label: {
          warningLabel(
            "Same keys as macOS native window dragging (⌃⌘ with a press), which is "
              + "turned on. Holding them will trigger this gesture too.")
        }
      }
    }
  }

  private func warningLabel(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.triangle.fill")
      .font(.callout)
      .foregroundStyle(.orange)
  }

  // MARK: Editor

  /// Standard form rows: a label and a control each, placed by the form.
  /// In the order one thinks about a gesture: what it does; how it is
  /// triggered (keys, then press); whether it brings the window forward; how
  /// it resizes, where that applies; and, below, its commands.
  @ViewBuilder private var editorRows: some View {
    // What.
    Picker("Action", selection: operation) {
      Text("Move").tag(WindowGesture.Operation.move)
      Text("Resize").tag(WindowGesture.Operation.resize)
      Text("macOS built-in move").tag(WindowGesture.Operation.nativeMove)
    }
    .pickerStyle(.segmented)

    // How: the keys, and the press.
    if gesture.operation == .nativeMove {
      // Fixed by macOS, so shown rather than offered.
      LabeledContent("Keys", value: "⌃ ⌘ — set by macOS")
      LabeledContent(Self.pressLabel, value: "Press and hold, then drag — set by macOS")
    } else {
      LabeledContent("Keys") {
        HStack(spacing: 6) {
          ForEach(ModifierSet.ordered, id: \.name) { entry in
            Toggle(ModifierSet.symbol(for: entry.name), isOn: modifier(entry.modifier))
              .toggleStyle(.button)
              .help(entry.name)
              .accessibilityLabel(entry.name)
          }
        }
      }
      Picker(Self.pressLabel, selection: press) {
        Text("None — just move the pointer").tag(Press.none)
        Text("Press and hold, then drag").tag(Press.held)
        Text("Virtual — held for you").tag(Press.virtual)
      }

      Toggle("Bring the window to the front", isOn: $row.gesture.bringsToFront)
    }

    // How it resizes — only for a resize.
    if gesture.operation == .resize {
      // One picker rather than two checkboxes: the modes exclude each other.
      Picker("Resize", selection: $row.gesture.resizeMode) {
        Text("Freely").tag(ResizeMode.free)
        Text("Around the center (mirrored on the opposite side)").tag(ResizeMode.symmetric)
        Text("Keeping the aspect ratio").tag(ResizeMode.aspectRatio)
      }
      Picker("Resize from", selection: $row.gesture.resizeFromNearestCorner) {
        Text("The bottom-right corner").tag(false)
        Text("The corner nearest the pointer").tag(true)
      }
    }

    // Any number of commands, each tied to one of the gesture's events.
    ForEach(row.commandIDs, id: \.self) { id in
      HStack(spacing: 8) {
        Picker("When", selection: command(id).phase) {
          Text("On begin").tag(GestureEvent.Phase.begin)
          Text("On end").tag(GestureEvent.Phase.end)
        }
        .labelsHidden()
        .fixedSize()
        TextField("Command", text: command(id).command, prompt: Text("Shell command"))
          .labelsHidden()
          .textFieldStyle(.roundedBorder)
          .font(.system(.body, design: .monospaced))
        Button {
          row.removeCommand(id)
        } label: {
          Image(systemName: "minus.circle")
        }
        .buttonStyle(.borderless)
        .help("Remove this command")
        .accessibilityLabel("Remove this command")
      }
    }
    LabeledContent("Commands") {
      Button("Add Command") {
        // Suggest the event that has no command yet: begin first, then end.
        let hasBegin = gesture.commands.contains { $0.phase == .begin }
        let hasEnd = gesture.commands.contains { $0.phase == .end }
        gesture.commands.append(GestureCommand(on: hasBegin && !hasEnd ? .end : .begin, run: ""))
      }
    }
  }

  /// The explanation under an expanded gesture: the section's footer.
  private var caption: String {
    var parts: [String] = []
    if gesture.operation == .nativeMove {
      parts.append(
        "macOS moves the window: hold ⌃⌘, press and hold anywhere in a window, and drag. "
          + "Poltergeist announces the drag's begin and end like any other gesture.")
    }
    if gesture.catchesPress {
      parts.append(
        "Press: a press is the mouse button or the trackpad held down. This is for "
          + "interoperability with tools that only react to a window being moved or resized "
          + "during a press, such as tiling window managers. "
          + (gesture.press == .held
            ? "You press and hold yourself; Poltergeist catches the press, so the app under "
              + "the pointer never sees a click. "
            : "You perform the gesture without pressing anything; every other app on the "
              + "system sees a press. ")
          + "Such tools usually also need the window to be the focused one, so “Bring the "
          + "window to the front” is turned on with a press; turn it off if yours does not.")
    }
    parts.append(
      "Commands run in order through /bin/sh and get the window as $POLTERGEIST_WINDOW_ID, "
        + "$POLTERGEIST_PID, … "
        + (gesture.operation == .nativeMove
          ? "Those set to “On begin” run as the drag starts; macOS does not wait for them."
          : "Those set to “On begin” finish before the window starts following the pointer."))
    return parts.joined(separator: "\n\n")
  }

  private static let pressLabel = "Press (mouse button or trackpad)"

  // MARK: Two-way bindings

  /// Changing to a native move takes on the keys macOS fixes for it, and
  /// drops the press setting; `WindowGesture` sees to both.
  private var operation: Binding<WindowGesture.Operation> {
    Binding(
      get: { gesture.operation },
      set: { newValue in
        gesture.operation = newValue
        onKeysChanged()
      }
    )
  }

  /// A change of press setting changes what sets the gesture off, so key
  /// clashes are re-checked like after a change of keys.
  private var press: Binding<Press> {
    Binding(
      get: { gesture.press },
      set: { newValue in
        // One write. Bringing the window to the front follows the press
        // setting — unless the user has set it apart from that default.
        var updated = gesture
        let followsDefault =
          updated.bringsToFront == WindowGesture.bringsToFrontByDefault(updated.press)
        updated.press = newValue
        if followsDefault {
          updated.bringsToFront = WindowGesture.bringsToFrontByDefault(newValue)
        }
        gesture = updated
        onKeysChanged()
      }
    )
  }

  /// A binding to the command with that identity, wherever it is in the
  /// list by now. It tolerates the command being gone: SwiftUI can still
  /// read a row's bindings while the row is being removed.
  private func command(_ id: UUID) -> Binding<GestureCommand> {
    Binding(
      get: {
        row.commandIDs.firstIndex(of: id).map { row.gesture.commands[$0] }
          ?? GestureCommand(on: .begin, run: "")
      },
      set: { newValue in
        guard let index = row.commandIDs.firstIndex(of: id) else { return }
        row.gesture.commands[index] = newValue
      }
    )
  }

  private func modifier(_ modifier: ModifierSet) -> Binding<Bool> {
    Binding(
      get: { gesture.modifiers.contains(modifier) },
      set: { isOn in
        if isOn {
          gesture.modifiers.insert(modifier)
        } else {
          gesture.modifiers.remove(modifier)
        }
        onKeysChanged()
      }
    )
  }
}
