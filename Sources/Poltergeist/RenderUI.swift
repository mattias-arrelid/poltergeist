import AppKit
import PoltergeistCore
import SwiftUI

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

  let settings = AppSettings()
  let status = SystemStatus()
  let settingsState = SettingsViewState()
  settingsState.expanded = Set(settings.rows.suffix(1).map(\.id))
  // POLTERGEIST_RENDER_FLASH=<row> shows that row in its highlighted state.
  if let row = ProcessInfo.processInfo.environment["POLTERGEIST_RENDER_FLASH"].flatMap(Int.init) {
    settingsState.flashing = Set(settings.rows.dropFirst(row).prefix(1).map(\.id))
  }
  render(
    SettingsView(settings: settings, state: settingsState, status: status, showInspector: {}),
    to: "\(directory)/settings.png")

  // The same window, but with a gesture expanded *after* it was first laid
  // out — the way a user does it. A layout that only works when it starts
  // out expanded shows up here and not above.
  let laterState = SettingsViewState()
  render(
    SettingsView(settings: settings, state: laterState, status: status, showInspector: {}),
    to: "\(directory)/settings-expanded-later.png",
    afterFirstLayout: { laterState.expanded = Set(settings.rows.prefix(1).map(\.id)) })

  // Without the permission: the row to drag the app into System Settings
  // appears. (Only from the built app; a bare binary has no app to drag.)
  render(
    SettingsView(
      settings: settings, state: SettingsViewState(),
      status: SystemStatus(isGranted: false, isListed: false),
      showInspector: {}),
    to: "\(directory)/settings-permission-needed.png")

  // The menu bar icon, enlarged: without and with errors, each also as the
  // menu bar dims it while gestures are off (approximated here).
  render(
    HStack(spacing: 24) {
      ForEach([false, true], id: \.self) { hasErrors in
        ForEach([1.0, 0.35], id: \.self) { opacity in
          if let icon = StatusItemController.icon(warning: hasErrors ? "new errors" : nil) {
            // Drawn by AppKit at its own size, as the menu bar draws it, and
            // only then enlarged: a symbol asked to draw itself larger fills
            // the space, and would look bigger here than it is next to the
            // other icon.
            let size = CGSize(width: icon.size.width * 4, height: icon.size.height * 4)
            let enlarged = NSImage(size: size, flipped: false) { _ in
              NSGraphicsContext.current?.cgContext.scaleBy(x: 4, y: 4)
              icon.draw(in: CGRect(origin: .zero, size: icon.size))
              return true
            }
            Image(nsImage: enlarged).opacity(opacity)
          }
        }
      }
    }
    .padding(24),
    to: "\(directory)/status-icons.png")

  // The inspector before anything has happened: no window, no gesture.
  render(
    InspectorView(state: InspectorState(), status: status, settingsReport: { "" }),
    to: "\(directory)/inspector-empty.png")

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
    isFullScreen: false, lookup: .hitTest)
  inspector.pointer = CGPoint(x: 310, y: 205)
  inspector.held = gesture.modifiers
  inspector.candidate = gesture
  inspector.active = gesture
  inspector.underPointer = window
  inspector.session = SessionSnapshot(
    gesture: gesture, window: window, corner: .topLeft, startFrame: window.frame,
    startPointer: CGPoint(x: 250, y: 160), pointer: inspector.pointer,
    targetFrame: CGRect(x: 260, y: 165, width: 840, height: 595),
    actualFrame: CGRect(x: 260, y: 165, width: 840, height: 600))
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
    to: "\(directory)/inspector.png")
}

@MainActor
private func render(_ view: some View, to path: String, afterFirstLayout: (() -> Void)? = nil) {
  // A real window paints its own background behind the content; the capture
  // does not, so paint it here or light-on-dark text lands on white.
  let host = NSHostingView(rootView: view.background(Color(nsColor: .windowBackgroundColor)))
  host.frame = CGRect(origin: .zero, size: host.fittingSize)
  // An off-screen window gives controls a backing store to draw into.
  let window = NSWindow(
    contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
  window.contentView = host
  host.layoutSubtreeIfNeeded()
  RunLoop.main.run(until: Date().addingTimeInterval(0.5))
  if let afterFirstLayout {
    afterFirstLayout()
    host.layoutSubtreeIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.8))
  }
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
