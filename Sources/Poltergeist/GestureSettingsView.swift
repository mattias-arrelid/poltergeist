import AppKit
import PoltergeistCore
import SwiftUI

/// Settings' second tab: the gestures as a list, with + and − under it, and
/// the selected one's editor beside it, as a Mac settings window lists
/// accounts or rules. One gesture's options at a time.
struct GestureSettingsView: View {
  @Bindable var settings: AppSettings
  @Bindable var state: SettingsViewState
  let status: SystemStatus
  /// For the preview to hold still while a gesture runs.
  var activity: GestureActivity?

  var body: some View {
    VStack(spacing: 0) {
      if status.grant != .all { permissionBanner }
      HStack(spacing: 0) {
        list
          .frame(minWidth: 240, idealWidth: 280, maxWidth: 340)
          .padding([.leading, .vertical], 20)
        detail
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .frame(
      minWidth: SettingsSize.minWidth, idealWidth: SettingsSize.idealWidth,
      minHeight: SettingsSize.minHeight, idealHeight: SettingsSize.idealHeight
    )
    .environment(activity)
    .onAppear { state.selectFirstIfNone(of: settings.rows) }
    .onChange(of: settings.rows.map(\.id)) { state.keepSelection(in: settings.rows) }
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
        settings.resetGestures()
        state.selection = settings.rows.first?.id
      }
    } message: {
      Text("Your gestures and their commands will be deleted.")
    }
  }

  // MARK: List

  private var list: some View {
    let conflicts = WindowGesture.conflicts(in: settings.gestures)
    return VStack(alignment: .leading, spacing: 6) {
      // The order matters, where gestures clash: the first one fires.
      List(selection: $state.selection) {
        ForEach(Array(settings.rows.enumerated()), id: \.element.id) { index, row in
          GestureListRow(
            row: binding(to: row),
            hasWarning: !warnings(for: row, hasClash: conflicts[index] != nil).isEmpty,
            onEnabledChanged: { isOn in
              state.gestureSwitched(row.id, on: isOn)
              state.flash(clashes(with: row.id))
            }
          )
          .listRowBackground(state.flashing.contains(row.id) ? Color.orange.opacity(0.3) : nil)
        }
        .onMove { settings.rows.move(fromOffsets: $0, toOffset: $1) }
      }
      .listStyle(.bordered)
      .onDeleteCommand(perform: deleteSelected)

      HStack(spacing: 2) {
        Button(action: addGesture) {
          Image(systemName: "plus").frame(minWidth: 22, minHeight: 22)
        }
        .help("Add a gesture")
        .accessibilityLabel("Add Gesture")
        Button(action: deleteSelected) {
          Image(systemName: "minus").frame(minWidth: 22, minHeight: 22)
        }
        .help("Delete the selected gesture")
        .accessibilityLabel("Delete Gesture")
        .disabled(state.selection == nil)
        Spacer()
        Menu {
          Button("Restore Defaults…") { state.isConfirmingRestore = true }
        } label: {
          Image(systemName: "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More")
      }
      .buttonStyle(.borderless)

      if settings.invalidGestureCount > 0 {
        Text(
          "\(settings.invalidGestureCount) gesture(s) in preferences are invalid. They are "
            + "ignored, and kept in preferences for you to correct."
        )
        .font(.subheadline)
        .foregroundStyle(.red)
        .fixedSize(horizontal: false, vertical: true)
      }
    }
  }

  // MARK: Detail

  @ViewBuilder private var detail: some View {
    if let row = settings.rows.first(where: { $0.id == state.selection }),
      let index = settings.rows.firstIndex(where: { $0.id == row.id })
    {
      let conflicts = WindowGesture.conflicts(in: settings.gestures)[index] ?? []
      GestureEditor(
        row: binding(to: row),
        previewSince: state.previewSince,
        warnings: warnings(for: row, hasClash: !conflicts.isEmpty),
        clashesWith: conflicts.map { settings.gestures[$0].title },
        onKeysChanged: {
          // Point at the gestures that already had these keys.
          state.flash(clashes(with: row.id))
        },
        onSetNativeDrag: { status.setSystemDrag($0) }
      )
      // A gesture's own form: scrolled to its top, its fields its own.
      .id(row.id)
      // The tab shown again (a tab that is not shown is taken out of the
      // window): the preview plays from the beginning.
      .onAppear { state.restartPreview() }
    } else if settings.rows.isEmpty {
      ContentUnavailableView {
        Label("No Gestures", systemImage: "macwindow.on.rectangle")
      } description: {
        Text("A gesture moves or resizes the window under the pointer while you hold its keys.")
      } actions: {
        Button("Add Gesture", action: addGesture)
      }
    } else {
      ContentUnavailableView(
        "No Gesture Selected", systemImage: "macwindow.on.rectangle",
        description: Text("Select a gesture to see it played and change it."))
    }
  }

  /// Gestures do nothing without the permission: said here too, with the
  /// same button as on the General tab.
  private var permissionBanner: some View {
    VStack(spacing: 0) {
      HStack {
        Label(
          status.isGranted
            ? "You have granted Poltergeist access to control select apps only: gestures do "
              + "nothing in other apps."
            : "Gestures do nothing until you grant Poltergeist access in "
              + "\(Permission.pane.name).",
          systemImage: "exclamationmark.triangle.fill"
        )
        .foregroundStyle(status.isGranted ? .orange : .red)
        Spacer()
        let step = state.permissionStep(isGranted: status.isGranted, isListed: status.isListed)
        Button(step == .ask ? "Request Access…" : "Open System Settings") {
          state.perform(step)
        }
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 10)
      Divider()
    }
  }

  // MARK: Actions

  private func addGesture() {
    let row = GestureRow(gesture: WindowGesture(operation: .move, modifiers: []))
    settings.rows.append(row)
    state.selection = row.id
  }

  /// Nothing to lose in a gesture without commands; ask otherwise.
  private func deleteSelected() {
    guard let id = state.selection, let row = settings.rows.first(where: { $0.id == id })
    else { return }
    if row.gesture.commands.contains(where: { !$0.command.isEmpty }) {
      state.pendingDeletion = id
    } else {
      delete(id)
    }
  }

  private func delete(_ id: GestureRow.ID) {
    if state.selection == id {
      state.selection = SettingsViewState.selection(afterDeleting: id, from: settings.rows)
    }
    state.flashing.remove(id)
    settings.rows.removeAll { $0.id == id }
  }

  // MARK: Lookups

  private func warnings(for row: GestureRow, hasClash: Bool) -> [GestureWarning] {
    GestureWarning.of(
      row.gesture, hasClash: hasClash, isNativeDragOn: status.systemDrag.isOn,
      // Without the permission at all the tab says so on its own.
      virtualPressArrives: status.grant.virtualPressArrives || !status.isGranted)
  }

  /// Presents a dialog for as long as an optional has a value.
  private func isPresented<Value>(
    _ keyPath: ReferenceWritableKeyPath<SettingsViewState, Value?>
  ) -> Binding<Bool> {
    Binding(
      get: { state[keyPath: keyPath] != nil },
      set: { if !$0 { state[keyPath: keyPath] = nil } })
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
}

/// A gesture in the list: its switch, its title, and what it does, with a
/// sign when something about it needs attention.
private struct GestureListRow: View {
  @Binding var row: GestureRow
  let hasWarning: Bool
  let onEnabledChanged: (Bool) -> Void

  var body: some View {
    HStack(spacing: 8) {
      Toggle(
        "Enabled",
        isOn: Binding(
          get: { row.gesture.isEnabled },
          set: {
            row.gesture.isEnabled = $0
            onEnabledChanged($0)
          })
      )
      .toggleStyle(.checkbox)
      .labelsHidden()
      .help("Turn this gesture on or off")
      // Which gesture, said: every row's switch is otherwise just "Enabled".
      .accessibilityLabel("Enable \(row.gesture.spokenTitle)")
      VStack(alignment: .leading, spacing: 2) {
        Text(row.gesture.title)
          .lineLimit(1)
          .accessibilityLabel(row.gesture.spokenTitle)
        // In full, like every summary: the row grows rather than cut it.
        Text(row.gesture.summary)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      .opacity(row.gesture.isEnabled ? 1 : 0.5)
      Spacer(minLength: 0)
      if hasWarning {
        Image(systemName: "exclamationmark.triangle.fill")
          .foregroundStyle(.orange)
          .help("Needs attention: select it to see why")
          .accessibilityLabel("Needs attention")
      }
    }
    .padding(.vertical, 4)
  }
}
