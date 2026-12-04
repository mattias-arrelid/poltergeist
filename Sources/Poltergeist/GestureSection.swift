import AppKit
import PoltergeistCore
import SwiftUI

/// One gesture, as a section of the form.
///
/// Its first row is a read-only summary with the on/off switch. Everything
/// else is a separate row that is present or absent: warnings, and the
/// editor's rows while the gesture is expanded. Every editor row is a
/// standard labelled control, so the form aligns labels and controls itself.
struct GestureSection: View {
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
      if isExpanded { Text(gesture.caption) }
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
        Text(gesture.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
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
            Toggle(entry.modifier.symbols, isOn: modifier(entry.modifier))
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
