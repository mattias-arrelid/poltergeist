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
    var level = LogLevel.info
    var isError: Bool { level == .error }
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
  /// When it ended: its demo starts from there.
  /// When the last gesture's demo starts: when that gesture ended, or when
  /// the inspector was opened, whichever is later.
  private(set) var demoSince = Date()
  /// The time, replaceable in tests.
  @ObservationIgnored var now: () -> Date = { Date() }
  /// The gesture in progress as it is, or else what the last one does,
  /// played over and over; before any, just a window.
  var diagram: GestureDiagramContent {
    if let session {
      return .scene(
        .live(
          gesture: session.gesture, corner: session.corner, start: session.startFrame,
          // What the window did, which an application that refuses a size
          // makes different from what was asked of it.
          frame: session.actualFrame ?? session.targetFrame, pointer: session.pointer,
          screen: session.screen))
    }
    if let lastSession {
      return .demo(
        GestureDemo(gesture: lastSession.gesture, nearestCorner: lastSession.corner),
        since: demoSince)
    }
    return .scene(.idle)
  }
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

  /// Whether the window under the pointer is asked of its application, for
  /// its title and what a gesture can do with it, rather than read from the
  /// window list alone. Off at every launch: on macOS 27.3 every application
  /// asked shows in the menu bar as controlled by Poltergeist, and under a
  /// grant for chosen apps one not chosen would be asked at a hover
  /// (docs/permissions.md).
  var asksApplications = false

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
    Trace.setSink { [weak self] text, level in
      // The first line of a batch schedules the flush; the others join it.
      guard incoming.add(text, level: level) else { return }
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
      demoSince = now()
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
  /// - Parameter probe: asks which of these windows a gesture would act on, and
  ///   whether to ask its application; the answer comes back through `receive`.
  func observe(
    held: ModifierSet, pointer: CGPoint, press: String, candidate: WindowGesture?,
    active: WindowGesture?, probe: (WindowsUnderPointer, _ asking: Bool) -> Void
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
    let under = WindowServer.underPointer(at: pointer)
    if let own = OwnWindow.of(under) {
      receive(.probed(own.info))
    } else {
      isProbing = true
      probe(under, asksApplications)
    }
  }

  func receive(_ event: WindowDriver.Event) {
    switch event {
    case .session(let snapshot):
      // At the driver's pace for the inspector (`reportInterval`), not the
      // pointer's.
      show(snapshot)
    case .probed(let info):
      isProbing = false
      if session == nil, underPointer != info { underPointer = info }
    case .noWindow, .notChosen:
      // The log already says why; the state row says "no usable window".
      break
    }
  }

  /// Only what changed is assigned: every assignment redraws whatever reads
  /// it, equal or not.
  private func show(_ snapshot: SessionSnapshot?) {
    if session != nil, snapshot == nil { demoSince = now() }
    if session != snapshot { session = snapshot }
    if let snapshot {
      if lastSession != snapshot { lastSession = snapshot }
      if underPointer != snapshot.window { underPointer = snapshot.window }
    }
  }

  /// The whole log as text, one timestamped entry per line, for pasting into
  /// a bug report.
  var logText: String {
    let format = Date.FormatStyle().hour().minute().second().secondFraction(.fractional(3))
    return "Poltergeist \(BuildInfo.summary)\n"
      + log.map { "\($0.time.formatted(format))  \(Self.marker($0.level))\($0.text)" }
      .joined(separator: "\n")
  }

  /// How a copied line says it is not ordinary.
  private static func marker(_ level: LogLevel) -> String {
    switch level {
    case .info: ""
    case .warning: "WARNING  "
    case .error: "ERROR  "
    }
  }

  func append(_ text: String, level: LogLevel = .info) {
    append([IncomingLines.Line(time: Date(), text: text, level: level)])
  }

  /// Adds lines to the log in one change, so the list is updated once.
  func append(_ lines: [IncomingLines.Line]) {
    guard !lines.isEmpty else { return }
    var log = log
    for line in lines {
      log.append(LogLine(id: nextLineID, time: line.time, text: line.text, level: line.level))
      nextLineID += 1
      if line.level == .error, !isVisible { unseenErrors += 1 }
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
    let level: LogLevel
  }

  private let lines = Mutex<[Line]>([])

  /// - Returns: whether it is the first line waiting, which has to see to
  ///   the flush.
  func add(_ text: String, level: LogLevel) -> Bool {
    lines.withLock { lines in
      lines.append(Line(time: Date(), text: text, level: level))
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

/// The inspector window's content: the permissions at a glance, two
/// columns-style forms side by side (what comes in on the left, the gesture
/// and its diagram on the right), and the log under both,
/// across the whole width. The system aligns and sizes them; nothing here is
/// positioned by hand.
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
  /// The preferences as text, for the log's **Copy** menu, asked for at the
  /// click.
  let settingsReport: () -> String
  /// For the last gesture's demo to hold still while the next one runs.
  var activity: GestureActivity?

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      PermissionsRow(status: status)
      // A thin line, as the settings window has above its version: the
      // permissions are about the app, the rest about what it sees.
      Divider()
      HStack(alignment: .top, spacing: 32) {
        Form {
          InputSection(state: state)
          WindowSection(state: state, status: status)
        }
        .formStyle(.columns)
        Form { GestureFacts(state: state) }
          .formStyle(.columns)
      }
      LogPanel(state: state, settingsReport: settingsReport)
    }
    .padding()
    .frame(minWidth: 760, idealWidth: 920)
    .environment(activity)
  }
}

// MARK: - Sections

/// The three things Poltergeist asks macOS for, one icon each: what is
/// missing stands out without reading, and the tooltip says what it costs.
private struct PermissionsRow: View {
  let status: SystemStatus

  var body: some View {
    HStack(spacing: 20) {
      // Named by what it allows: "Permission" said nothing once macOS let
      // it cover some apps only.
      switch status.grant {
      case .all:
        Status("Can control all apps", tone: .allowed, help: permissionHelp)
      case .chosenApps:
        Status("Can control chosen apps", tone: .partly, help: permissionHelp)
      case .none:
        Status("Can control no apps", tone: .missing, help: permissionHelp)
      }
      Status(
        "Virtual press", tone: status.mayPostEvents ? .allowed : .partly,
        help: InspectorText.postEventsHelp(
          isAllowed: status.mayPostEvents, grant: status.grant))
    }
    .font(.callout)
  }

  private var permissionHelp: String {
    InspectorText.permissionHelp(grant: status.grant)
  }
}

/// One thing Poltergeist asks macOS for: a check when it is there; when it
/// is not, red if nothing works without it, orange if something does not.
private struct Status: View {
  enum Tone {
    case allowed, partly, missing
  }

  let title: String
  let tone: Tone
  let help: String

  init(_ title: String, tone: Tone, help: String) {
    self.title = title
    self.tone = tone
    self.help = help
  }

  var body: some View {
    Label {
      Text(title)
    } icon: {
      switch tone {
      case .allowed:
        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
      case .partly:
        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
      case .missing:
        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
      }
    }
    .help(help)
  }
}

private struct InputSection: View {
  let state: InspectorState

  var body: some View {
    Section {
      Fact("Pointer", InspectorText.point(state.pointer))
      Fact("Keys held", state.held.isEmpty ? "—" : state.held.names.joined(separator: "+"))
      Fact("Press", state.press)
      Fact("Selects", state.candidate?.label ?? "—")
      Fact(
        "State",
        InspectorText.state(
          active: state.active, selected: state.candidate, hasSession: state.session != nil))
    } header: {
      Heading("Input")
    }
  }
}

private struct WindowSection: View {
  @Bindable var state: InspectorState
  let status: SystemStatus

  var body: some View {
    Section {
      let window = state.underPointer
      Fact("Application", window?.applicationDescription ?? placeholder)
      Fact("Title", window?.title?.ifEmpty("—") ?? "—")
      Fact("Process ID", window.map { String($0.processID) } ?? "—")
      Fact("Window ID", window.map { $0.windowID.map(String.init) ?? "unknown" } ?? "—")
      Fact("Frame", window.map { InspectorText.rect($0.frame) } ?? "—")
      Fact("Can", window?.capabilities ?? "—")
      Fact("Found by", window?.lookup.rawValue ?? "—")
      Toggle(isOn: $state.asksApplications) {
        Text("Ask its app").foregroundStyle(.secondary)
      }
      .help(
        "Ask the application under the pointer about its window, for its title and what a "
          + "gesture can do with it. macOS then shows Poltergeist as controlling every app the "
          + "pointer passes over. Off again when Poltergeist quits.")
    } header: {
      Heading("Window under pointer")
    }
  }

  private var placeholder: String {
    status.isGranted ? "— no window here" : "— needs the permission"
  }
}

private struct GestureFacts: View {
  let state: InspectorState

  var body: some View {
    Section {
      let session = state.session ?? state.lastSession
      let gesture = session?.gesture
      Fact("Gesture", gesture?.operation.displayName ?? "— none yet")
      Fact("Keys", gesture.map { $0.modifiers.isEmpty ? "—" : $0.keys } ?? "—")
      Fact("Press", gesture.map { ($0.requiresPress ? .held : $0.press).displayName } ?? "—")
      Fact("Dragging", session?.corner?.displayName ?? "—")
      Fact("Mode", session?.corner == nil ? "—" : gesture?.resizeMode.phrase ?? "—")
      Fact("Pointer Δ", session?.pointerDelta ?? "—")
      Fact("Start", session.map { InspectorText.rect($0.startFrame) } ?? "—")
      Fact("Asked for", session.map { InspectorText.rect($0.targetFrame) } ?? "—")
      Fact("Got", session?.actualDescription ?? "—")
      // A row like the others, with a label, under the rows it draws: the
      // left column is longer, and beside them it took the values' width.
      LabeledContent {
        // Its first text, the title over the keys, lines up with the label.
        GestureDiagram(content: state.diagram)
      } label: {
        Text("Diagram").foregroundStyle(.secondary)
      }
    } header: {
      Heading(state.session != nil ? "Current gesture" : "Last gesture")
    }
  }
}

private struct LogPanel: View {
  /// Red for what the user can fix, orange for what they cannot.
  private static func color(_ level: LogLevel) -> AnyShapeStyle {
    switch level {
    case .info: AnyShapeStyle(.primary)
    case .warning: AnyShapeStyle(.orange)
    case .error: AnyShapeStyle(.red)
    }
  }

  @Bindable var state: InspectorState
  let settingsReport: () -> String

  var body: some View {
    // Filtered once per update, not once for the list and once for the scroll.
    let shown = state.shownLog
    VStack(alignment: .leading, spacing: 8) {
      Text("Log").font(.headline)
      ScrollViewReader { proxy in
        List(shown) { line in
          HStack(alignment: .firstTextBaseline) {
            Text(
              line.time,
              format: .dateTime.hour().minute().second().secondFraction(.fractional(3))
            )
            .foregroundStyle(.secondary)
            Text(line.text).textSelection(.enabled)
              .foregroundStyle(Self.color(line.level))
          }
          .font(.callout.monospaced())
          .id(line.id)
        }
        .listStyle(.bordered)
        // The one flexible part of the window: it takes whatever height is left.
        .frame(minHeight: 100, idealHeight: 160, maxHeight: .infinity)
        .onChange(of: shown.last?.id) { _, last in
          if let last { proxy.scrollTo(last, anchor: .bottom) }
        }
      }
      // Under the lines they act on: what is shown on the left, what is done
      // with it on the right.
      HStack {
        Toggle("Detailed", isOn: $state.isDetailed)
          .help("Also log every input and state change behind a gesture")
        Toggle("Errors only", isOn: $state.showsOnlyErrors)
          .help("Show only what went wrong, such as commands that failed")
        Toggle("System log", isOn: $state.isSystemLogged)
          .help(
            "Also send the log to the macOS unified log (Console), until Poltergeist quits. "
              + "It contains window titles and your commands.")
        Spacer()
        // A click copies the log; the arrow offers the preferences too, for
        // a bug report.
        Menu {
          Button("Copy Log") { Pasteboard.copy(state.logText) }
          Button("Copy Settings") { Pasteboard.copy(settingsReport()) }
          Button("Copy Log and Settings") {
            Pasteboard.copy(settingsReport() + "\n\n" + state.logText)
          }
        } label: {
          Text("Copy")
        } primaryAction: {
          Pasteboard.copy(state.logText)
        }
        .fixedSize()
        .help(
          "Copy the whole log. The arrow also offers the preferences as Poltergeist "
            + "understands them, which contain your commands.")
        Button("Clear") { state.clearShownLog() }
          .help(state.showsOnlyErrors ? "Remove the errors from the log" : "Empty the log")
      }
    }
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
