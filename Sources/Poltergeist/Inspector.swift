import AppKit
import PoltergeistCore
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
  /// window server alone. Off at every launch: every application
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

/// Red for what the user can fix, orange for what they cannot.
extension InspectorState.LogLine: LogLine {
  var colour: NSColor {
    switch level {
    case .info: .labelColor
    case .warning: .systemOrange
    case .error: .systemRed
    }
  }
}

/// The inspector window's content: the permissions at a glance, two columns
/// of facts side by side (what comes in on the left, the gesture and its
/// diagram on the right), and the log under both, across the whole width,
/// taking the room that is left.
///
/// Each value follows the state it shows by itself, and nothing else does.
/// That matters: the pointer position changes many times a second, and one
/// label is set for it.
///
/// Every column always shows the same rows, with dashes when there is
/// nothing to say, and values take the width they are given: a display that
/// changes size with its data makes the whole window jump.
final class InspectorView: VStack {
  static let minimumSize = CGSize(width: 760, height: 560)
  static let idealSize = CGSize(width: 920, height: 760)

  /// - Parameter settingsReport: the preferences as text, for the log's
  ///   **Copy** menu, asked for at the click.
  convenience init(
    state: InspectorState, status: SystemStatus,
    settingsReport: @escaping @MainActor () -> String
  ) {
    let input = Facts {
      Facts.heading("Input")
      Facts.fact("Pointer") { InspectorText.point(state.pointer) }
      Facts.fact("Keys held") {
        state.held.isEmpty ? "—" : state.held.names.joined(separator: "+")
      }
      Facts.fact("Press") { state.press }
      Facts.fact("Selects") { state.candidate?.label ?? "—" }
      Facts.fact("State") {
        InspectorText.state(
          active: state.active, selected: state.candidate, hasSession: state.session != nil)
      }

      Facts.heading("Window under pointer")
      Facts.fact("Application") {
        state.underPointer?.applicationDescription
          ?? (status.isGranted ? "— no window here" : "— needs the permission")
      }
      Facts.fact("Title") { state.underPointer?.title?.ifEmpty("—") ?? "—" }
      Facts.fact("Process ID") { state.underPointer.map { String($0.processID) } ?? "—" }
      Facts.fact("Window ID") {
        state.underPointer.map { $0.windowID.map(String.init) ?? "unknown" } ?? "—"
      }
      Facts.fact("Frame") { state.underPointer.map { InspectorText.rect($0.frame) } ?? "—" }
      Facts.fact("Can") { state.underPointer?.capabilities ?? "—" }
      Facts.fact("Found by") { state.underPointer?.lookup.rawValue ?? "—" }
      Facts.custom("", Self.asksApplications(state))
    }
    let session: @MainActor () -> SessionSnapshot? = { state.session ?? state.lastSession }
    let gesture = Facts {
      Facts.heading { state.session != nil ? "Current gesture" : "Last gesture" }
      Facts.fact("Gesture") { session()?.gesture.operation.displayName ?? "— none yet" }
      Facts.fact("Keys") {
        session().map { $0.gesture.modifiers.isEmpty ? "—" : $0.gesture.keys } ?? "—"
      }
      Facts.fact("Press") {
        session().map { ($0.gesture.requiresPress ? .held : $0.gesture.press).displayName } ?? "—"
      }
      Facts.fact("Dragging") { session()?.corner?.displayName ?? "—" }
      Facts.fact("Mode") {
        session()?.corner == nil ? "—" : session()?.gesture.resizeMode.phrase ?? "—"
      }
      Facts.fact("Pointer Δ") { session()?.pointerDelta ?? "—" }
      Facts.fact("Start") { session().map { InspectorText.rect($0.startFrame) } ?? "—" }
      Facts.fact("Asked for") { session().map { InspectorText.rect($0.targetFrame) } ?? "—" }
      Facts.fact("Got") { session()?.actualDescription ?? "—" }
      // A row like the others, with a label, under the rows it draws: its
      // first text, the title over the keys, beside the label.
      Facts.custom("Diagram", GestureDiagram { state.diagram })
    }
    let permissionReport: @MainActor () -> String = {
      "Permission\n" + Permission.report.joined(separator: "\n")
    }
    let clear = Button("Clear") { state.clearShownLog() }.observe {
      $0.toolTip = state.showsOnlyErrors ? "Remove the errors from the log" : "Empty the log"
    }
    // A click copies the log; the arrow offers the rest too, for a bug report.
    let copy = MenuButton(
      "Copy",
      actions: [
        ("Copy Log", { Pasteboard.copy(state.logText) }),
        ("Copy Permission Report", { Pasteboard.copy(permissionReport()) }),
        ("Copy Settings", { Pasteboard.copy(settingsReport()) }),
        (
          "Copy Everything",
          // The settings say what macOS answers about the permission too.
          {
            Pasteboard.copy([settingsReport(), "Log\n" + state.logText].joined(separator: "\n\n"))
          }
        ),
      ])
    copy.toolTip =
      "Copy the whole log. The arrow also offers what macOS answers about the permission, and "
      + "the preferences as Poltergeist understands them, which contain your commands."
    let log = LogView { state.shownLog }
    self.init(spacing: 0) {
      VStack(spacing: 16, insets: NSEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)) {
        Self.permissions(status)
        // A thin line, as the settings window has above its version: the
        // permissions are about the app, the rest about what it sees.
        Divider()
        HStack(spacing: 32, alignment: .top, distribution: .fillEqually) {
          input
          gesture
        }
      }
      Divider()
      // As in Peka's Troubleshooting: the log's name, what is shown of it,
      // and what is done with it, over the lines.
      HStack(spacing: 12, insets: .init(horizontal: 20, vertical: 8)) {
        Label("Log", style: .headline)
        Self.checkbox(
          "Detailed", Bound(get: { state.isDetailed }, set: { state.isDetailed = $0 }),
          help: "Also log every input and state change behind a gesture")
        Self.checkbox(
          "Errors only",
          Bound(get: { state.showsOnlyErrors }, set: { state.showsOnlyErrors = $0 }),
          help: "Show only what went wrong, such as commands that failed")
        Self.checkbox(
          "System log", Bound(get: { state.isSystemLogged }, set: { state.isSystemLogged = $0 }),
          help: "Also send the log to the macOS unified log (Console), until Poltergeist quits. "
            + "It contains window titles and your commands.")
        Spacer()
        copy
        clear
      }
      log
    }
    // The one flexible part of the window: it takes whatever height is left.
    log.heightAnchor.constraint(greaterThanOrEqualToConstant: 100).isActive = true
  }

  private static func checkbox(_ title: String, _ bound: Bound<Bool>, help: String) -> Checkbox {
    let box = Checkbox(title, bound)
    box.toolTip = help
    return box
  }

  /// The things Poltergeist asks macOS for, one sign each: what is missing
  /// stands out without reading, and the tooltip says what it costs.
  private static func permissions(_ status: SystemStatus) -> NSView {
    HStack(spacing: 20) {
      // Named by what it allows: "Permission" said nothing once macOS let
      // it cover some apps only.
      StatusSign().observe { sign in
        let help = InspectorText.permissionHelp(grant: status.grant)
        switch status.grant {
        case .all: sign.show("Can control all apps", .allowed, help: help)
        case .chosenApps: sign.show("Can control chosen apps", .partly, help: help)
        case .none: sign.show("Can control no apps", .missing, help: help)
        }
      }
      StatusSign().observe { sign in
        sign.show(
          "Virtual press", status.mayPostEvents ? .allowed : .partly,
          help: InspectorText.postEventsHelp(
            isAllowed: status.mayPostEvents, grant: status.grant))
      }
      Spacer()
    }
  }

  private static func asksApplications(_ state: InspectorState) -> NSView {
    let box = Checkbox(
      "Ask its app", Bound(get: { state.asksApplications }, set: { state.asksApplications = $0 }))
    box.attributedTitle = NSAttributedString(
      string: "Ask its app",
      attributes: [
        .foregroundColor: NSColor.secondaryLabelColor, .font: TextStyle.body.font,
      ])
    box.toolTip =
      "Ask the application under the pointer about its window, for its title and what a "
      + "gesture can do with it. macOS then shows Poltergeist as controlling every app the "
      + "pointer passes over. Off again when Poltergeist quits."
    return box
  }
}

/// One thing Poltergeist asks macOS for: a check when it is there; when it
/// is not, red if nothing works without it, orange if something does not.
private final class StatusSign: NSStackView {
  enum Tone {
    case allowed, partly, missing
  }

  private let image = NSImageView()
  private let label = NSTextField(labelWithString: "")

  override init(frame: NSRect) {
    super.init(frame: frame)
    orientation = .horizontal
    spacing = 6
    image.symbolConfiguration = .init(textStyle: .callout)
    label.font = .preferredFont(forTextStyle: .callout)
    addArrangedSubview(image)
    addArrangedSubview(label)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  func show(_ title: String, _ tone: Tone, help: String) {
    if label.stringValue != title { label.stringValue = title }
    let (symbol, colour): (String, NSColor) =
      switch tone {
      case .allowed: ("checkmark.circle.fill", .systemGreen)
      case .partly: ("exclamationmark.triangle.fill", .systemOrange)
      case .missing: ("exclamationmark.triangle.fill", .systemRed)
      }
    image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    image.contentTintColor = colour
    toolTip = help
  }
}

/// Facts in two columns: what each is, quieter than the values (the labels
/// never change, the values are what one is watching), and its value,
/// which takes the width that is left.
private final class Facts: VStack {
  /// One line of the two columns.
  struct Line {
    fileprivate let label: NSTextField?
    fileprivate let value: NSView
    fileprivate var isHeading = false
    fileprivate var isAtTop = false
  }

  @resultBuilder
  enum Builder {
    static func buildBlock(_ lines: Line...) -> [Line] { lines }
  }

  convenience init(@Builder _ lines: () -> [Line]) {
    let lines = lines()
    // The names in a column as wide as the widest of them.
    let width = ceil(lines.compactMap(\.label?.intrinsicContentSize.width).max() ?? 0)
    let rows = lines.map { line in
      let name = line.label ?? NSTextField(labelWithString: "")
      name.alignment = .right
      name.width(width)
      return HStack(spacing: 8, alignment: line.isAtTop ? .top : .firstBaseline) {
        name
        line.value
      }
    }
    let headings = zip(lines, rows).filter(\.0.isHeading).map(\.1)
    self.init(spacing: 2) { rows }
    // A section's title, set apart from the section above it.
    for (index, row) in arrangedSubviews.enumerated() where index > 0 {
      if headings.contains(where: { $0 === row }) {
        setCustomSpacing(12, after: arrangedSubviews[index - 1])
      }
    }
    setHuggingPriority(.required, for: .vertical)
  }

  static func heading(_ title: String) -> Line {
    heading { title }
  }

  static func heading(_ title: @escaping @MainActor () -> String) -> Line {
    let label = Label(style: .headline, text: title)
    label.maximumNumberOfLines = 1
    label.lineBreakMode = .byTruncatingTail
    return Line(label: nil, value: label, isHeading: true)
  }

  /// A value that follows the state, selectable. It takes the width it is
  /// given rather than asking for its own: a long window title is cut in the
  /// middle, not allowed to widen the window.
  static func fact(_ label: String, _ value: @escaping @MainActor () -> String) -> Line {
    let field = NSTextField(labelWithString: "")
    field.font = TextStyle.monospaced.font
    field.isSelectable = true
    field.lineBreakMode = .byTruncatingMiddle
    field.setContentCompressionResistancePriority(.init(1), for: .horizontal)
    field.setContentHuggingPriority(.init(1), for: .horizontal)
    field.observe { field in
      let value = value()
      if field.stringValue != value { field.stringValue = value }
    }
    return Line(label: name(label), value: field)
  }

  static func custom(_ label: String, _ view: NSView) -> Line {
    // At its own width, at the left of the values' column.
    Line(
      label: label.isEmpty ? nil : name(label),
      value: HStack {
        view
        Spacer()
      }, isAtTop: true)
  }

  private static func name(_ label: String) -> NSTextField {
    let field = NSTextField(labelWithString: label)
    field.textColor = .secondaryLabelColor
    field.setContentHuggingPriority(.required, for: .horizontal)
    field.setContentCompressionResistancePriority(.required, for: .horizontal)
    return field
  }
}
