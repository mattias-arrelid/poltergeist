import AppKit
import PoltergeistCore
import SwiftUI

/// The gesture selected in the list, as a grouped form: what needs
/// attention, its preview, its options, and its commands. Every row is a
/// standard labelled control, so the form aligns labels and controls itself.
struct GestureEditor: View {
  @Binding var row: GestureRow
  /// When the gesture was selected: its preview plays from there.
  let previewSince: Date
  /// What needs attention, as `GestureWarning.of` says.
  let warnings: [GestureWarning]
  /// Titles of the other enabled gestures with the same keys.
  let clashesWith: [String]
  /// Called after this gesture's keys or press setting changed.
  let onKeysChanged: () -> Void
  /// Turns the macOS native window dragging setting on or off.
  let onSetNativeDrag: (Bool) -> Void

  /// The row's gesture. Everything below reads and edits this.
  private var gesture: WindowGesture {
    get { row.gesture }
    nonmutating set { row.gesture = newValue }
  }

  var body: some View {
    Form {
      Section {
        preview
      } header: {
        Text(gesture.title).accessibilityLabel(gesture.spokenTitle)
      }
      Section {
        optionRows
      }
      // Under the options, not over them: a warning comes and goes as keys
      // are clicked, and the rows being clicked must not move.
      if !warnings.isEmpty {
        Section {
          ForEach(warnings, id: \.self) { warning in
            let message = warning.message(clashesWith: clashesWith)
            if let turnOn = warning.turnsNativeDrag {
              LabeledContent {
                Button(turnOn ? "Turn On" : "Turn Off") { onSetNativeDrag(turnOn) }
              } label: {
                warningLabel(message)
              }
            } else if warning.wantsAllApps {
              LabeledContent {
                Button("Open System Settings") { Permission.perform(.openSettings) }
              } label: {
                warningLabel(message)
              }
            } else {
              warningLabel(message)
            }
          }
        }
      }
      Section {
        commandRows
      } footer: {
        // Selectable, so the notification's name can be copied.
        Text(
          "Every begin and end is also posted as the distributed notification "
            + "\(GestureEvent.notificationName), with the window and the keys, for your own "
            + "apps to listen to."
        )
        .textSelection(.enabled)
      }
    }
    .formStyle(.grouped)
  }

  private func warningLabel(_ text: String) -> some View {
    Label(text, systemImage: "exclamationmark.triangle.fill")
      .foregroundStyle(.orange)
  }

  // MARK: Editor

  /// What it comes to, acted out.
  @ViewBuilder private var preview: some View {
    // What it comes to, acted out: the same drawing as the inspector's. A
    // row across the whole width: the title and its description, as a
    // labelled row has them, and below them the keys and the windows side by
    // side, or the windows under the keys where the window is too narrow.
    // Switched off, it does nothing, so the preview does nothing either: it
    // holds its first moment, before any key goes down.
    let demo = GestureDemo(gesture: gesture)
    let content: GestureDiagramContent =
      gesture.isEnabled
      ? .demo(demo, since: previewSince) : .scene(demo.scene(at: GestureDemo.restTime))
    GestureDiagram(content: content) { scene in
      StackedRow(
        "Preview",
        description: "This gesture as set up below, played over and over while it is on. It "
          + "follows every change."
      ) {
        ViewThatFits(in: .horizontal) {
          HStack(alignment: .center, spacing: 16) {
            GestureKeys(scene: scene)
            Spacer(minLength: 0)
            GestureSceneView(scene: scene, scale: Self.previewScale)
          }
          VStack(alignment: .leading, spacing: 12) {
            GestureKeys(scene: scene)
            GestureSceneView(scene: scene, scale: Self.previewScale)
          }
        }
        // The drawing, not the row's title and description: dimmed while the
        // gesture is off, and explained by its tooltip.
        .opacity(gesture.isEnabled ? 1 : 0.5)
        .help(content.legend)
      }
    }
  }

  /// The options, in the order one thinks about a gesture: what it does; how
  /// it is triggered (keys, then press); whether it brings the window
  /// forward; how it resizes, where that applies.
  @ViewBuilder private var optionRows: some View {
    // Each row's explanation is its label's second text, which the form shows
    // as the row's description, as System Settings does. The same whatever
    // is chosen in the row, so that the row keeps its height.

    // What.
    StackedRow(
      "Action",
      description: "Poltergeist moves or resizes the window while you hold the keys. macOS "
        + "built-in move is macOS's own ⌃⌘-drag, with a press; Poltergeist announces its begin "
        + "and end like any other gesture."
    ) {
      Picker("Action", selection: operation) {
        Text("Move").tag(WindowGesture.Operation.move)
        Text("Resize").tag(WindowGesture.Operation.resize)
        Text("macOS built-in move").tag(WindowGesture.Operation.nativeMove)
      }
      .pickerStyle(.segmented)
      .labelsHidden()
      .fixedSize()
    }

    // How: the keys, and the press. A native move has macOS's, shown in the
    // same rows as a gesture of Poltergeist's, but not to be changed.
    let isNative = gesture.operation == .nativeMove
    StackedRow(
      "Keys",
      description: "Hold them all; the gesture begins when the pointer moves. A macOS built-in "
        + "move has macOS's: ⌃⌘, with a press anywhere in the window."
    ) {
      HStack(spacing: 6) {
        ForEach(ModifierSet.ordered, id: \.name) { entry in
          Toggle(entry.modifier.symbols, isOn: modifier(entry.modifier))
            .toggleStyle(.button)
            .help(entry.name)
            .accessibilityLabel(entry.name)
        }
      }
      .disabled(isNative)
    }
    // Where a press is defined, the one place "mouse button" is said.
    let pressDescription =
      "The mouse button or the trackpad held down. Some tools, tiling window managers among "
      + "them, only follow a window moved during a press. Poltergeist catches yours, so it "
      + "never reaches the app under the pointer, or holds one for you."
    if isNative {
      DescribedRow("Press", description: pressDescription) {
        Text("Press and hold, then drag — set by macOS").foregroundStyle(.secondary)
      }
    } else {
      DescribedRow("Press", description: pressDescription) {
        Picker("Press", selection: press) {
          Text("None — just move the pointer").tag(Press.none)
          Text("Press and hold, then drag").tag(Press.held)
          Text("Virtual — held for you").tag(Press.virtual)
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
      }
      DescribedRow(
        "Bring the window to the front",
        description: "And make it the focused one as the gesture begins, as pressing on it "
          + "would. Tools that need a press usually need this too, so it turns on with one."
      ) {
        Toggle("Bring the window to the front", isOn: $row.gesture.bringsToFront)
          .toggleStyle(.switch)
          .labelsHidden()
      }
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
  }

  /// Any number of commands, each tied to one of the gesture's events, under
  /// the row that says how they run and adds one.
  @ViewBuilder private var commandRows: some View {
    DescribedRow("Commands", description: gesture.commandsDescription) {
      Button("Add Command") {
        // Suggest the event that has no command yet: begin first, then end.
        let hasBegin = gesture.commands.contains { $0.phase == .begin }
        let hasEnd = gesture.commands.contains { $0.phase == .end }
        gesture.commands.append(GestureCommand(on: hasBegin && !hasEnd ? .end : .begin, run: ""))
      }
    }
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
  }

  /// The preview's windows, larger than the inspector's.
  private static let previewScale: CGFloat = 1.35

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

/// A row whose control is too wide to sit beside its label: the title and
/// its description, as a labelled row has them, and the control under them,
/// at the left, at its own width.
private struct StackedRow<Control: View>: View {
  let title: String
  let description: String
  @ViewBuilder let control: () -> Control

  init(_ title: String, description: String, @ViewBuilder control: @escaping () -> Control) {
    self.title = title
    self.description = description
    self.control = control
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      RowTitle(title: title, description: description)
      control()
    }
    .padding(.vertical, 4)
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

/// A row with a description and its control to the right, centred against
/// the title and description together, as System Settings has it: a form's
/// own labelled row keeps the control level with the title, however long
/// the description below it runs.
struct DescribedRow<Control: View>: View {
  let title: String
  let description: String
  @ViewBuilder let control: () -> Control

  init(_ title: String, description: String, @ViewBuilder control: @escaping () -> Control) {
    self.title = title
    self.description = description
    self.control = control
  }

  var body: some View {
    HStack(alignment: .center, spacing: 16) {
      RowTitle(title: title, description: description)
      Spacer(minLength: 0)
      control()
    }
    .padding(.vertical, 4)
  }
}

/// A row's title, and its description under it in the form's description
/// style.
struct RowTitle: View {
  let title: String
  let description: String

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(title)
      Text(description).font(.subheadline).foregroundStyle(.secondary)
    }
  }
}
