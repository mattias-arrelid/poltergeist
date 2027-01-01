import AppKit
import PoltergeistCore

/// The gesture selected in the list, as a form: its preview, its options,
/// what needs attention, and its commands. Every row follows the gesture
/// by itself, and writes to it in one change.
final class GestureEditor: NSView {
  /// The preview's windows, larger than the inspector's.
  private static let previewScale: CGFloat = 1.35

  convenience init(_ id: GestureRow.ID, _ model: GesturesModel) {
    self.init(frame: .zero)
    // The gesture as it is; as it last was once it is gone, which the
    // editor then is too.
    var last = model.row(id) ?? GestureRow(gesture: WindowGesture(operation: .move, modifiers: []))
    let row: @MainActor () -> GestureRow = {
      if let row = model.row(id) { last = row }
      return last
    }
    let gesture: @MainActor () -> WindowGesture = { row().gesture }
    let edit: @MainActor (@escaping (inout WindowGesture) -> Void) -> Void = { change in
      model.edit(id) { change(&$0.gesture) }
    }
    /// A change of what sets the gesture off: key clashes are pointed at.
    let editKeys: @MainActor (@escaping (inout WindowGesture) -> Void) -> Void = { change in
      edit(change)
      model.flashClashes(with: id)
    }
    let isNative: @MainActor () -> Bool = { gesture().operation == .nativeMove }

    let form = Form {
      Section(title: { gesture().title }) {
        Self.preview(gesture, since: { model.state.previewSince })
      }
      // The options, in the order one thinks about a gesture: what it does;
      // how it is triggered (keys, then press); whether it brings the window
      // forward; how it resizes, where that applies. Each row's explanation
      // is the same whatever is chosen in it, so that the row keeps its height.
      Section {
        // What. Changing to a native move takes on the keys macOS fixes for
        // it, and drops the press setting; `WindowGesture` sees to both.
        Row(
          "Action",
          description: "Poltergeist moves or resizes the window while you hold the keys. "
            + "macOS built-in move is macOS's own ⌃⌘-drag, with a press; Poltergeist announces "
            + "its begin and end like any other gesture.",
          under: Segments(
            "Action",
            Bound(
              get: { gesture().operation.rawValue },
              set: { value in
                guard let operation = WindowGesture.Operation(rawValue: value) else { return }
                editKeys { $0.operation = operation }
              }),
            options: WindowGesture.Operation.allCases.map { Option($0.rawValue, $0.displayName) }))

        // How: the keys, and the press. A native move has macOS's, shown in
        // the same rows as a gesture of Poltergeist's, but not to be changed.
        Row(
          "Keys",
          description: "Hold them all; the gesture begins when the pointer moves. A macOS "
            + "built-in move has macOS's: ⌃⌘, with a press anywhere in the window.",
          under: HStack(spacing: 6, alignment: .centerY) {
            for entry in ModifierSet.ordered {
              ToggleButton(
                entry.modifier.symbols, named: entry.name,
                Bound(
                  get: { gesture().modifiers.contains(entry.modifier) },
                  set: { isOn in
                    editKeys {
                      if isOn {
                        $0.modifiers.insert(entry.modifier)
                      } else {
                        $0.modifiers.remove(entry.modifier)
                      }
                    }
                  })
              ).enabled { !isNative() }
            }
            Spacer()
          })
        // Where a press is defined, the one place "mouse button" is said.
        Row(
          "Press",
          description: "The mouse button or the trackpad held down. Some tools, tiling window "
            + "managers among them, only follow a window moved during a press. Poltergeist "
            + "catches yours, so it never reaches the app under the pointer, or holds one for "
            + "you.",
          control: HStack {
            Label("Press and hold, then drag — set by macOS", colour: .secondaryLabelColor)
              .visible(isNative)
            Popup(
              "Press",
              Bound(
                get: { gesture().press.rawValue },
                set: { value in
                  guard let press = Press(rawValue: value) else { return }
                  // One write. Bringing the window to the front follows the
                  // press setting — unless the user has set it apart from
                  // that default.
                  editKeys {
                    let followsDefault =
                      $0.bringsToFront == WindowGesture.bringsToFrontByDefault($0.press)
                    $0.press = press
                    if followsDefault {
                      $0.bringsToFront = WindowGesture.bringsToFrontByDefault(press)
                    }
                  }
                }),
              options: [
                Option(Press.none.rawValue, "None — just move the pointer"),
                Option(Press.held.rawValue, "Press and hold, then drag"),
                Option(Press.virtual.rawValue, "Virtual — held for you"),
              ]
            ).visible { !isNative() }
          }.fixedWidth())
        Row(
          "Bring the window to the front",
          description: "And make it the focused one as the gesture begins, as pressing on it "
            + "would. Tools that need a press usually need this too, so it turns on with one.",
          isOn: Bound(
            get: { gesture().bringsToFront }, set: { isOn in edit { $0.bringsToFront = isOn } })
        ).visible { !isNative() }

        // How it resizes — only for a resize. One picker rather than two
        // checkboxes: the modes exclude each other.
        Row(
          "Resize",
          control: Popup(
            "Resize",
            Bound(
              get: { gesture().resizeMode.rawValue },
              set: { value in
                guard let mode = ResizeMode(rawValue: value) else { return }
                edit { $0.resizeMode = mode }
              }),
            options: [
              Option(ResizeMode.free.rawValue, "Freely"),
              Option(
                ResizeMode.symmetric.rawValue, "Around the center (mirrored on the opposite side)"),
              Option(ResizeMode.aspectRatio.rawValue, "Keeping the aspect ratio"),
            ])
        ).visible { gesture().operation == .resize }
        Row(
          "Resize from",
          control: Popup(
            "Resize from",
            Bound(
              get: { gesture().resizeFromNearestCorner ? "nearest" : "bottomRight" },
              set: { value in edit { $0.resizeFromNearestCorner = value == "nearest" } }),
            options: [
              Option("bottomRight", "The bottom-right corner"),
              Option("nearest", "The corner nearest the pointer"),
            ])
        ).visible { gesture().operation == .resize }
      }
      // Under the options, not over them: a warning comes and goes as keys
      // are clicked, and the rows being clicked must not move.
      Section {
        Rows(
          warnings: {
            let titles = model.clashTitles(id)
            return model.warnings(id).map {
              Warning(warning: $0, message: $0.message(clashesWith: titles))
            }
          }, text: \.message, fix: \.fix
        ) { fix in
          switch fix {
          case .nativeDrag(let on):
            Button(on ? "Turn On" : "Turn Off") { model.status.setSystemDrag(on) }
          case .allApps:
            Button("Open System Settings") { Permission.perform(.openSettings) }
          }
        }
      }.visible { !model.warnings(id).isEmpty }
      // Any number of commands, each tied to one of the gesture's events,
      // under the row that says how they run and adds one.
      Section(
        // Selectable, so the notification's name can be copied.
        footer: "Every begin and end is also posted as the distributed notification "
          + "\(GestureEvent.notificationName), with the window and the keys, for your own apps "
          + "to listen to.", isFooterSelectable: true
      ) {
        Row(
          "Commands", description: { gesture().commandsDescription },
          control: Button("Add Command") {
            edit {
              // Suggest the event that has no command yet: begin first, then end.
              let hasBegin = $0.commands.contains { $0.phase == .begin }
              let hasEnd = $0.commands.contains { $0.phase == .end }
              $0.commands.append(GestureCommand(on: hasBegin && !hasEnd ? .end : .begin, run: ""))
            }
          })
        Rows({ row().commandIDs }) { command in Self.row(forCommand: command, of: id, model) }
      }
    }
    addSubview(form)
    form.pin(to: self)
  }

  /// What it comes to, acted out: the same drawing as the inspector's. A
  /// row across the whole width: the title and its description, and below
  /// them the keys and the windows side by side, or the windows under the
  /// keys where the window is too narrow. Switched off, the gesture does
  /// nothing, so the preview does nothing either: it holds its first
  /// moment, before any key goes down.
  private static func preview(
    _ gesture: @escaping @MainActor () -> WindowGesture, since: @escaping @MainActor () -> Date
  ) -> Row {
    let diagram = GestureDiagram(.besideWhereItFits, scale: previewScale) {
      let gesture = gesture()
      let demo = GestureDemo(gesture: gesture)
      return gesture.isEnabled
        ? .demo(demo, since: since()) : .scene(demo.scene(at: GestureDemo.restTime))
    }
    // The drawing, not the row's title and description: dimmed while the
    // gesture is off, and explained by its tooltip.
    diagram.observe { $0.alphaValue = gesture().isEnabled ? 1 : 0.5 }
    return Row(
      "Preview",
      description: "This gesture as set up below, played over and over while it is on. It "
        + "follows every change.", under: diagram)
  }

  /// A warning as it is shown: said with the titles of the gestures it is
  /// about, which change.
  private struct Warning: Equatable {
    let warning: GestureWarning
    let message: String

    /// What settles it, where that is not in the gesture itself.
    enum Fix: Equatable {
      /// macOS's native window dragging, turned on or off.
      case nativeDrag(Bool)
      /// Access to every application.
      case allApps
    }

    var fix: Fix? {
      warning.turnsNativeDrag.map(Fix.nativeDrag) ?? (warning.wantsAllApps ? .allApps : nil)
    }
  }

  /// One command: the event it runs on, what is run, and the button that
  /// removes it. By identity, wherever it is among the commands by now.
  private static func row(
    forCommand command: UUID, of id: GestureRow.ID, _ model: GesturesModel
  ) -> Row {
    let current: @MainActor () -> GestureCommand = {
      guard let row = model.row(id), let index = row.commandIDs.firstIndex(of: command) else {
        return GestureCommand(on: .begin, run: "")
      }
      return row.gesture.commands[index]
    }
    let edit: @MainActor (@escaping (inout GestureCommand) -> Void) -> Void = { change in
      model.edit(id) { row in
        guard let index = row.commandIDs.firstIndex(of: command) else { return }
        change(&row.gesture.commands[index])
      }
    }
    let when = Popup(
      "When",
      Bound(
        get: { current().phase.rawValue },
        set: { value in
          guard let phase = GestureEvent.Phase(rawValue: value) else { return }
          edit { $0.phase = phase }
        }),
      options: [
        Option(GestureEvent.Phase.begin.rawValue, "On begin"),
        Option(GestureEvent.Phase.end.rawValue, "On end"),
      ])
    // Beside a field, it has a field's edge.
    when.isBordered = true
    return Row(
      HStack(spacing: 8) {
        when
        Field(
          "Command",
          Bound(get: { current().command }, set: { text in edit { $0.command = text } }),
          prompt: "Shell command")
        Button(symbol: "minus.circle", named: "Remove this command") {
          model.edit(id) { $0.removeCommand(command) }
        }
      })
  }
}
