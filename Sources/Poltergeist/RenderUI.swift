import AppKit
import PoltergeistCore

/// `Poltergeist --render-ui <directory>`: draws the settings and inspector windows
/// into PNG files without showing them. A development aid for checking layout
/// from a session that has no screen; `scripts/dev.py render` runs it.
@MainActor
func renderUI(to directory: String?) {
  guard let directory else {
    FileHandle.standardError.write(Data("usage: Poltergeist --render-ui <directory>\n".utf8))
    exit(2)
  }
  _ = NSApplication.shared
  // The demos in their still, so that every render is the same.
  GestureDiagramContent.isFrozen = true

  let settings = AppSettings()
  let status = SystemStatus()
  let settingsState = SettingsViewState()
  settingsState.selection = settings.rows.last?.id
  // POLTERGEIST_RENDER_FLASH=<row> shows that row in its highlighted state.
  if let row = ProcessInfo.processInfo.environment["POLTERGEIST_RENDER_FLASH"].flatMap(Int.init) {
    settingsState.flashing = Set(settings.rows.dropFirst(row).prefix(1).map(\.id))
  }
  let size = SettingsSize.ideal
  render(
    GeneralSettingsView(
      settings: settings, state: settingsState, status: status, showInspector: {}),
    size: size, to: "\(directory)/settings-general.png")
  render(
    GestureSettingsView(settings: settings, state: settingsState, status: status),
    size: size, to: "\(directory)/settings-gestures.png")
  // The whole of a gesture's editor, which scrolls in the window.
  render(
    GestureSettingsView(settings: settings, state: settingsState, status: status),
    size: CGSize(width: size.width, height: 1500), to: "\(directory)/settings-gestures-tall.png")

  // The same tab, but with a gesture selected *after* it was first laid
  // out — the way a user does it. A layout that only works for the gesture
  // it opened on shows up here and not above. It opens on the first gesture,
  // so this needs two or more (the defaults have two).
  let laterState = SettingsViewState()
  render(
    GestureSettingsView(settings: settings, state: laterState, status: status),
    size: size, to: "\(directory)/settings-selected-later.png",
    afterFirstLayout: { laterState.selection = settings.rows.last?.id })

  // Without the permission: the row that says how to give it appears, and
  // the Gestures tab says where to go.
  let missing = SystemStatus(grant: .none, isListed: false)
  render(
    VStack(spacing: 0) {
      GeneralSettingsView(
        settings: settings, state: SettingsViewState(), status: missing, showInspector: {}
      ).height(size.height)
      Divider()
      GestureSettingsView(settings: settings, state: SettingsViewState(), status: missing)
        .height(size.height)
    },
    size: CGSize(width: size.width, height: 2 * size.height + 1),
    to: "\(directory)/settings-permission-needed.png")

  // Allowed for chosen apps, after a gesture on one that is not:
  // the row offering to allow it.
  let chosen = SystemStatus(
    grant: .chosenApps, isListed: true,
    refusedApp: RefusedApp(bundleIdentifier: "com.apple.TextEdit"))
  render(
    GeneralSettingsView(
      settings: settings, state: SettingsViewState(), status: chosen, showInspector: {}),
    size: size, to: "\(directory)/settings-chosen-apps.png")

  // A gesture with two warnings: the keys of another, and a virtual press
  // that cannot arrive. Its own settings, not the account's.
  AppSettings.withScratch { settings in
    settings.rows = GestureRow.rows(
      for: [
        WindowGesture(operation: .move, modifiers: [.control, .option], press: .virtual),
        WindowGesture(operation: .resize, modifiers: [.control, .option]),
      ], keeping: [])
    let state = SettingsViewState()
    state.selection = settings.rows.first?.id
    render(
      GestureSettingsView(settings: settings, state: state, status: chosen),
      size: CGSize(width: size.width, height: 1500),
      to: "\(directory)/settings-gesture-warnings.png")
  }

  // On screen at the first gesture refused on such an app.
  render(
    padded(NoticeView(PermissionText.refusedNotice("TextEdit")), by: 24),
    to: "\(directory)/notice.png")

  // The menu bar icon, enlarged: without and with errors, each also as the
  // menu bar dims it while gestures are off (approximated here).
  render(
    padded(
      HStack(spacing: 24) {
        for hasErrors in [false, true] {
          for opacity in [1.0, 0.35] { statusIcon(hasErrors: hasErrors, opacity: opacity) }
        }
      }, by: 24),
    to: "\(directory)/status-icons.png")

  // The inspector before anything has happened: no window, no gesture.
  render(
    InspectorView(state: InspectorState(), status: status, settingsReport: { "" }),
    size: InspectorView.idealSize, to: "\(directory)/inspector-empty.png")

  let inspector = InspectorState()
  let gesture =
    settings.gestures.first { $0.operation == .resize }
    ?? WindowGesture(operation: .resize, modifiers: [.fn])
  let window = WindowInfo(
    processID: 1234, bundleIdentifier: "com.example.editor", applicationName: "Editor",
    title:
      "A very long page title, the kind a web browser tab has — it must be cut short, not widen the panel",
    windowID: 5678,
    frame: CGRect(x: 200, y: 120, width: 900, height: 640), canMove: true, canResize: true,
    isFullScreen: false, lookup: .windowID)
  inspector.pointer = CGPoint(x: 310, y: 205)
  inspector.held = gesture.modifiers
  inspector.candidate = gesture
  inspector.active = gesture
  inspector.underPointer = window
  inspector.session = SessionSnapshot(
    gesture: gesture, window: window, corner: .topLeft, startFrame: window.frame,
    startPointer: CGPoint(x: 250, y: 160), pointer: inspector.pointer,
    targetFrame: CGRect(x: 260, y: 165, width: 840, height: 595),
    actualFrame: CGRect(x: 260, y: 165, width: 840, height: 600),
    screen: CGRect(x: 0, y: 0, width: 1728, height: 1117))
  inspector.append(
    "begin resize: operation=resize pid=1234 windowID=5678 x=200 y=120 width=900 height=640")
  inspector.append(
    "$ aerospace layout --window-id $POLTERGEIST_WINDOW_ID floating\n  exit 0 in 21 ms")
  inspector.append(
    "$ notify-resize\n  exit 127 in 4 ms\n  sh: notify-resize: command not found\n"
      + "  on begin of \(gesture.label)",
    level: .error)
  inspector.append(
    "\(gesture.label): could not resize the TextEdit window because it did not answer in time",
    level: .warning)
  render(
    InspectorView(state: inspector, status: status, settingsReport: { "" }),
    size: InspectorView.idealSize, to: "\(directory)/inspector.png")

  renderDiagrams(to: "\(directory)/gesture-diagrams.png")
}

/// The demo of each kind of gesture, at moments through it: resting, keys
/// down, under way, arrived (the still), let go.
@MainActor
private func renderDiagrams(to path: String) {
  func gesture(
    _ operation: WindowGesture.Operation, _ press: Press = .none, bringsToFront: Bool = false,
    mode: ResizeMode = .free, nearest: Bool = false
  ) -> WindowGesture {
    WindowGesture(
      operation: operation, modifiers: [.control, .command], resizeFromNearestCorner: nearest,
      resizeMode: mode, press: press, bringsToFront: bringsToFront)
  }
  let gestures = [
    gesture(.move),
    gesture(.move, .virtual, bringsToFront: true),
    gesture(.move, .held),
    {
      var both = gesture(.move)
      both.commands = [
        GestureCommand(on: .begin, run: "begin-command"),
        GestureCommand(on: .end, run: "end-command"),
      ]
      return both
    }(),
    gesture(.nativeMove),
    gesture(.resize, .held, bringsToFront: true),
    gesture(.resize, mode: .symmetric),
    gesture(.resize, mode: .aspectRatio),
    gesture(.resize, nearest: true),
  ]
  let times = [0.2, 1.3, 1.9, GestureDemo.stillTime, 3.4]
  let grid = NSGridView()
  grid.rowSpacing = 8
  grid.columnSpacing = 8
  for gesture in gestures {
    let label = Label(gesture.label, style: .description)
    label.width(160)
    grid.addRow(
      with: [label]
        + times.map { time in
          GestureDiagram { .scene(GestureDemo(gesture: gesture).scene(at: time)) }
        })
  }
  render(padded(grid, by: 16), to: path)
}

/// The menu bar icon, four times its size.
@MainActor
private func statusIcon(hasErrors: Bool, opacity: Double) -> NSView {
  guard let icon = StatusItemController.icon(warning: hasErrors ? "new errors" : nil) else {
    return NSView()
  }
  // Drawn by AppKit at its own size, as the menu bar draws it, and only
  // then enlarged: a symbol asked to draw itself larger fills the space,
  // and would look bigger here than it is next to the other icon.
  let size = CGSize(width: icon.size.width * 4, height: icon.size.height * 4)
  let view = NSImageView(
    image: NSImage(size: size, flipped: false) { _ in
      NSGraphicsContext.current?.cgContext.scaleBy(x: 4, y: 4)
      icon.draw(in: CGRect(origin: .zero, size: icon.size))
      return true
    })
  view.alphaValue = opacity
  return view
}

@MainActor
private func padded(_ view: NSView, by margin: CGFloat) -> NSView {
  let padded = NSView()
  padded.addSubview(view)
  view.pin(to: padded, insets: NSEdgeInsets(horizontal: margin, vertical: margin))
  return padded
}

/// Draws `view` into a file: at `size`, or at the size it asks for.
@MainActor
private func render(
  _ view: NSView, size: CGSize? = nil, to path: String, afterFirstLayout: (() -> Void)? = nil
) {
  // A real window paints its own background behind the content; the capture
  // does not, so paint it here or light-on-dark text lands on white.
  let host = Backdrop()
  host.addSubview(view)
  view.pin(to: host)
  host.frame = CGRect(origin: .zero, size: size ?? host.fittingSize)
  // An off-screen window gives controls a backing store to draw into.
  let window = NSWindow(
    contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
  window.contentView = host
  // With turns of the run loop between: text is measured at the width the
  // first pass gives it, and what follows the model is set.
  host.layoutSubtreeIfNeeded()
  RunLoop.main.run(until: Date().addingTimeInterval(0.3))
  if let afterFirstLayout {
    afterFirstLayout()
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.5))
  }
  host.layoutSubtreeIfNeeded()
  guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
    FileHandle.standardError.write(Data("could not create a bitmap for \(path)\n".utf8))
    exit(1)
  }
  host.cacheDisplay(in: host.bounds, to: bitmap)
  guard let data = bitmap.representation(using: .png, properties: [:]) else { exit(1) }
  do {
    try data.write(to: URL(fileURLWithPath: path))
    print("wrote \(path) (\(Int(host.bounds.width))×\(Int(host.bounds.height)))")
  } catch {
    FileHandle.standardError.write(
      Data("could not write \(path): \(error.localizedDescription)\n".utf8))
    exit(1)
  }
}

/// A window's background, without the window.
private final class Backdrop: NSView {
  override func draw(_ dirtyRect: NSRect) {
    NSColor.windowBackgroundColor.setFill()
    bounds.fill()
  }
}
