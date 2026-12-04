import AppKit
import PoltergeistCore
import SwiftUI
import Synchronization

/// Live state for the inspector window: what the app sees and what it is doing.
@MainActor
@Observable
final class InspectorState {
  struct LogLine: Identifiable {
    let id: Int
    let time: Date
    let text: String
    /// Something that went wrong, such as a command that failed.
    var isError = false
  }

  /// Nothing below is updated while the window is closed.
  private(set) var isVisible = false
  /// Accessibility coordinates.
  var pointer = CGPoint.zero
  var held: ModifierSet = []
  /// Whether the system reports a press (mouse button or trackpad held
  /// down), and who is holding it.
  var press = "none"
  /// The gesture the held keys select (it starts once the pointer moves).
  var candidate: WindowGesture?
  var active: WindowGesture?
  var underPointer: WindowInfo?
  var session: SessionSnapshot?
  /// The most recent gesture, kept after it ends so it can be read at leisure.
  var lastSession: SessionSnapshot?
  var log: [LogLine] = []
  /// Whether the log shows its errors only.
  var showsOnlyErrors = false
  /// The errors logged since the window was last open. Errors are the one
  /// thing kept while it is closed, and the menu bar icon says there are some.
  private(set) var unseenErrors = 0
  /// Whether the log also shows how decisions were reached; see `Trace`.
  var isDetailed = Trace.isDetailed.load(ordering: .relaxed) {
    didSet { Trace.isDetailed.store(isDetailed, ordering: .relaxed) }
  }

  /// Whether the log also goes to the macOS unified log; see `Trace`.
  var isSystemLogged = Trace.isSystemLogged.load(ordering: .relaxed) {
    didSet { Trace.isSystemLogged.store(isSystemLogged, ordering: .relaxed) }
  }

  @ObservationIgnored private var nextLineID = 0
  @ObservationIgnored private var isProbing = false
  @ObservationIgnored private var lastProbe = Date.distantPast
  @ObservationIgnored private var lastPointerUpdate = Date.distantPast

  private static let maximumLogLines = 2000
  /// How far past `maximumLogLines` the log may grow before it is cut back:
  /// cutting at every line moved the whole array each time.
  private static let logSlack = 200
  /// How long lines from the log wait to be shown together: with **Detailed**
  /// on they come at pointer rate, and the list is updated once per batch.
  private static let logFlushInterval: Duration = .milliseconds(50)

  /// How often the pointer readout is refreshed. Mouse events come far faster
  /// than anyone can read coordinates, and each refresh is work on the main
  /// thread, which the rest of the UI (menus included) shares.
  private static let pointerInterval: TimeInterval = 1.0 / 20

  /// How often the window under the pointer is looked up.
  private static let probeInterval: TimeInterval = 0.1

  /// Starts keeping errors, from now until the app quits; and every line
  /// while the window is open.
  func collectErrors() {
    let incoming = IncomingLines()
    Trace.setSink { [weak self] text, isError in
      // The first line of a batch schedules the flush; the others join it.
      guard incoming.add(text, isError: isError) else { return }
      Task { @MainActor in
        try? await Task.sleep(for: Self.logFlushInterval)
        self?.append(incoming.takeAll())
      }
    }
  }

  /// The lines the log shows.
  var shownLog: [LogLine] {
    showsOnlyErrors ? log.filter(\.isError) : log
  }

  /// Removes the lines the log shows: all of them, or with "Errors only" on
  /// just the errors.
  func clearShownLog() {
    if showsOnlyErrors { log.removeAll(where: \.isError) } else { log = [] }
  }

  /// Called when the window opens or closes.
  func setVisible(_ visible: Bool) {
    isVisible = visible
    if visible {
      unseenErrors = 0
      Trace.isWanted.store(true, ordering: .relaxed)
    } else {
      Trace.isWanted.store(false, ordering: .relaxed)
      session = nil
      isProbing = false
    }
  }

  /// Takes in what the gesture controller sees, at pointer rate. Assigns only
  /// what changed.
  ///
  /// - Parameter probe: asks for the window under a point; the answer comes
  ///   back through `receive`.
  func observe(
    held: ModifierSet, pointer: CGPoint, press: String, candidate: WindowGesture?,
    active: WindowGesture?, probe: (CGPoint) -> Void
  ) {
    let now = Date()
    // Keys and gesture state are shown promptly; only the pointer position —
    // the one value that changes continuously — is rate limited.
    if now.timeIntervalSince(lastPointerUpdate) >= Self.pointerInterval {
      lastPointerUpdate = now
      self.pointer = pointer
    }
    if self.held != held { self.held = held }
    if self.candidate != candidate { self.candidate = candidate }
    if self.active != active { self.active = active }
    if self.press != press { self.press = press }

    // Look up the window under the pointer, but not while a gesture owns the
    // Accessibility queue, and never more than one lookup at a time.
    guard active == nil, !isProbing, now.timeIntervalSince(lastProbe) >= Self.probeInterval
    else { return }
    lastProbe = now
    if let own = OwnWindow.under(pointer) {
      receive(.probed(own.info))
    } else {
      isProbing = true
      probe(pointer)
    }
  }

  func receive(_ event: WindowDriver.Event) {
    switch event {
    case .session(let snapshot):
      session = snapshot
      if let snapshot {
        lastSession = snapshot
        underPointer = snapshot.window
      }
    case .probed(let info):
      isProbing = false
      if session == nil, underPointer != info { underPointer = info }
    case .noWindow:
      // The log already says why; the state row says "no usable window".
      break
    }
  }

  /// The whole log as text, one timestamped entry per line, for pasting into
  /// a bug report.
  var logText: String {
    let format = Date.FormatStyle().hour().minute().second().secondFraction(.fractional(3))
    return "Poltergeist \(BuildInfo.summary)\n"
      + log.map { "\($0.time.formatted(format))  \($0.isError ? "ERROR  " : "")\($0.text)" }
      .joined(separator: "\n")
  }

  func append(_ text: String, isError: Bool = false) {
    append([IncomingLines.Line(time: Date(), text: text, isError: isError)])
  }

  /// Adds lines to the log in one change, so the list is updated once.
  func append(_ lines: [IncomingLines.Line]) {
    guard !lines.isEmpty else { return }
    var log = log
    for line in lines {
      log.append(LogLine(id: nextLineID, time: line.time, text: line.text, isError: line.isError))
      nextLineID += 1
      if line.isError, !isVisible { unseenErrors += 1 }
    }
    if log.count > Self.maximumLogLines + Self.logSlack {
      log.removeFirst(log.count - Self.maximumLogLines)
    }
    self.log = log
  }
}

/// Log lines from any thread, waiting to be added to the inspector's log
/// on the main actor.
final class IncomingLines: Sendable {
  struct Line: Sendable {
    let time: Date
    let text: String
    let isError: Bool
  }

  private let lines = Mutex<[Line]>([])

  /// - Returns: whether it is the first line waiting, which has to see to
  ///   the flush.
  func add(_ text: String, isError: Bool) -> Bool {
    lines.withLock { lines in
      lines.append(Line(time: Date(), text: text, isError: isError))
      return lines.count == 1
    }
  }

  func takeAll() -> [Line] {
    lines.withLock { lines in
      defer { lines = [] }
      return lines
    }
  }
}

/// The inspector window's content: one columns-style form, which lines up
/// every label and value in the window, and a list for the log. The system
/// aligns and sizes them; nothing here is positioned by hand.
///
/// Each section is its own view, reading only the state it shows. That
/// matters: the pointer position changes many times a second, and with one big
/// view every change re-evaluated and laid out the whole window on the main
/// thread — enough to make the app's own menu sluggish.
///
/// Every section always shows the same rows, with dashes when there is
/// nothing to say, and values take the width they are given: a display that
/// changes size with its data makes the whole window jump.
struct InspectorView: View {
  let state: InspectorState
  let status: SystemStatus
  /// The text **Copy Settings** copies, asked for at the click.
  let settingsReport: () -> String

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Form {
        InputSection(state: state, status: status)
        WindowSection(state: state, status: status)
        GestureFacts(state: state)
      }
      .formStyle(.columns)
      LogPanel(state: state)
      Button("Copy Settings") { Pasteboard.copy(settingsReport()) }
        .controlSize(.small)
        .help(
          "Copy the preferences as Poltergeist understands them, for a bug report. "
            + "They contain your commands.")
    }
    .padding()
    .frame(minWidth: 460, idealWidth: 520)
  }
}

// MARK: - Sections

private struct InputSection: View {
  let state: InspectorState
  let status: SystemStatus

  var body: some View {
    Section {
      Fact("Permission", status.isGranted ? "granted" : "not granted — gestures are ignored")
      Fact(
        "Post events",
        status.mayPostEvents ? "allowed" : "not allowed — a virtual press may not arrive")
      Fact(
        "Input monitoring",
        status.mayListenToInput ? "allowed" : "not allowed — needed only if keys go unseen")
      Fact("Pointer", InspectorText.point(state.pointer))
      Fact("Keys held", state.held.isEmpty ? "—" : state.held.names.joined(separator: "+"))
      Fact("Press", state.press)
      Fact("Selects", state.candidate?.label ?? "—")
      Fact("State", stateText)
    } header: {
      Heading("Input")
    }
  }

  private var stateText: String {
    guard let active = state.active else {
      return state.candidate == nil ? "idle" : "armed — waiting for pointer movement"
    }
    guard state.session != nil else {
      return "\(active.operation.rawValue) requested, no usable window"
    }
    return switch active.operation {
    case .move: "moving"
    case .resize: "resizing"
    case .nativeMove: "macOS is moving the window"
    }
  }
}

private struct WindowSection: View {
  let state: InspectorState
  let status: SystemStatus

  var body: some View {
    Section {
      let window = state.underPointer
      Fact("Application", window.map(application) ?? placeholder)
      Fact("Title", window?.title?.ifEmpty("—") ?? "—")
      Fact("Process ID", window.map { String($0.processID) } ?? "—")
      Fact("Window ID", window.map { $0.windowID.map(String.init) ?? "unknown" } ?? "—")
      Fact("Frame", window.map { InspectorText.rect($0.frame) } ?? "—")
      Fact("Can", window.map(capabilities) ?? "—")
      Fact("Found by", window?.lookup.rawValue ?? "—")
    } header: {
      Heading("Window under pointer")
    }
  }

  private var placeholder: String {
    status.isGranted ? "— no window here" : "— needs the permission"
  }

  private func application(_ window: WindowInfo) -> String {
    [window.applicationName, window.bundleIdentifier.map { "(\($0))" }]
      .compactMap { $0 }.joined(separator: " ").ifEmpty("pid \(window.processID)")
  }

  private func capabilities(_ window: WindowInfo) -> String {
    if window.isFullScreen { return "nothing — full screen" }
    let abilities = [window.canMove ? "move" : nil, window.canResize ? "resize" : nil].compactMap {
      $0
    }
    return abilities.isEmpty ? "nothing — fixed window" : abilities.joined(separator: ", ")
  }
}

private struct GestureFacts: View {
  let state: InspectorState

  var body: some View {
    Section {
      let session = state.session ?? state.lastSession
      let gesture = session?.gesture
      Fact(
        "Gesture", gesture?.operation.displayName ?? "— hold a gesture's keys and move the pointer")
      Fact("Keys", gesture.map { $0.modifiers.isEmpty ? "—" : $0.keys } ?? "—")
      Fact("Press", gesture.map { ($0.requiresPress ? .held : $0.press).displayName } ?? "—")
      Fact("Dragging", session?.corner?.displayName ?? "—")
      Fact("Mode", session?.corner == nil ? "—" : gesture?.resizeMode.phrase ?? "—")
      Fact("Pointer Δ", session.map(pointerDelta) ?? "—")
      Fact("Start", session.map { InspectorText.rect($0.startFrame) } ?? "—")
      Fact("Asked for", session.map { InspectorText.rect($0.targetFrame) } ?? "—")
      Fact("Got", session.flatMap(got) ?? "—")
      // Always drawn — an empty window outline before the first gesture.
      GestureDiagram(session: session, isLive: state.session != nil)
        .frame(width: 130, height: 96)
    } header: {
      Heading(state.session != nil ? "Current gesture" : "Last gesture")
    }
  }

  private func pointerDelta(_ session: SessionSnapshot) -> String {
    let dx = Int((session.pointer.x - session.startPointer.x).rounded())
    let dy = Int((session.pointer.y - session.startPointer.y).rounded())
    return "\(dx), \(dy)"
  }

  private func got(_ session: SessionSnapshot) -> String? {
    guard let actual = session.actualFrame else { return nil }
    let refused = !ResizeGeometry.took(actual.size, asked: session.targetFrame.size)
    return InspectorText.rect(actual) + (refused ? "  (size refused)" : "")
  }
}

private struct LogPanel: View {
  @Bindable var state: InspectorState

  var body: some View {
    // Filtered once per update, not once for the list and once for the scroll.
    let shown = state.shownLog
    GroupBox {
      ScrollViewReader { proxy in
        List(shown) { line in
          HStack(alignment: .firstTextBaseline) {
            Text(
              line.time,
              format: .dateTime.hour().minute().second().secondFraction(.fractional(3))
            )
            .foregroundStyle(.secondary)
            Text(line.text).textSelection(.enabled)
              .foregroundStyle(line.isError ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
          }
          .font(.caption.monospaced())
          .id(line.id)
        }
        // The one flexible part of the window: it takes whatever height is left.
        .frame(minHeight: 100, idealHeight: 160, maxHeight: .infinity)
        .onChange(of: shown.last?.id) { _, last in
          if let last { proxy.scrollTo(last, anchor: .bottom) }
        }
      }
    } label: {
      LabeledContent("Log") {
        HStack {
          Toggle("Detailed", isOn: $state.isDetailed)
            .help("Also log every input and state change behind a gesture")
          Toggle("Errors only", isOn: $state.showsOnlyErrors)
            .help("Show only what went wrong, such as commands that failed")
          Toggle("System log", isOn: $state.isSystemLogged)
            .help(
              "Also send the log to the macOS unified log (Console), until Poltergeist quits. "
                + "It contains window titles and your commands.")
          Button("Copy") { Pasteboard.copy(state.logText) }
            .help("Copy the whole log")
          Button("Clear") { state.clearShownLog() }
            .help(state.showsOnlyErrors ? "Remove the errors from the log" : "Empty the log")
        }
        .controlSize(.small)
      }
    }
  }
}

// MARK: - Building blocks

/// The general pasteboard, for the windows' Copy buttons.
enum Pasteboard {
  static func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
  }
}

/// A section's title, set apart from the section above it.
private struct Heading: View {
  let title: String

  init(_ title: String) {
    self.title = title
  }

  var body: some View {
    Text(title).font(.headline).padding(.top, 8)
  }
}

/// One label–value row of the form.
private struct Fact: View {
  let label: String
  let value: String

  init(_ label: String, _ value: String) {
    self.label = label
    self.value = value
  }

  var body: some View {
    LabeledContent {
      // Takes the width it is given rather than asking for its own: a long
      // window title is cut in the middle, not allowed to widen the window.
      Text(value)
        .monospaced()
        .textSelection(.enabled)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: .infinity, alignment: .leading)
    } label: {
      // Quieter than the values: the labels never change, the values are
      // what one is watching.
      Text(label).foregroundStyle(.secondary)
    }
  }
}

private enum InspectorText {
  static func point(_ point: CGPoint) -> String {
    "\(Int(point.x.rounded())), \(Int(point.y.rounded()))"
  }

  static func rect(_ rect: CGRect) -> String {
    "\(point(rect.origin))  \(Int(rect.width.rounded()))×\(Int(rect.height.rounded()))"
  }
}

/// A schematic of the gesture: the window, the corner that follows the pointer
/// (filled dot) and the point that stays put (ring). Before any gesture, just
/// the window.
private struct GestureDiagram: View {
  let session: SessionSnapshot?
  let isLive: Bool

  var body: some View {
    GeometryReader { geometry in
      let box = CGRect(origin: .zero, size: geometry.size).insetBy(dx: 14, dy: 14)
      let tint: Color = isLive ? .accentColor : .secondary
      ZStack {
        RoundedRectangle(cornerRadius: 6)
          .strokeBorder(tint.opacity(0.7), lineWidth: 1.5)
          .background(RoundedRectangle(cornerRadius: 6).fill(tint.opacity(0.08)))
          .frame(width: box.width, height: box.height)
          .position(x: box.midX, y: box.midY)
        if let session, let corner = session.corner {
          let mode = session.gesture.resizeMode
          let anchor = ResizeGeometry.anchor(of: box, corner: corner, mode: mode)
          let dragged = CGPoint(
            x: corner.isLeft ? box.minX : box.maxX, y: corner.isTop ? box.minY : box.maxY)
          Path { path in
            path.move(to: anchor)
            path.addLine(to: dragged)
          }
          .stroke(tint.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
          Circle().strokeBorder(tint, lineWidth: 2).frame(width: 12, height: 12).position(anchor)
          Circle().fill(tint).frame(width: 12, height: 12).position(dragged)
        } else if session != nil {
          Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
            .font(.title2)
            .foregroundStyle(tint)
            .position(x: box.midX, y: box.midY)
        }
      }
    }
    .help("Filled dot: follows the pointer. Ring: stays in place.")
    // A picture of what the rows above it say in words.
    .accessibilityHidden(true)
  }
}

extension String {
  fileprivate func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
