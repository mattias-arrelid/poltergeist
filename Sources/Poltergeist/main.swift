import AppKit
import PoltergeistCore
import Synchronization

let usage = """
  usage: Poltergeist [option]

    (no option)            run the app
    --print-settings       print the preferences as the app understands them
    --export-settings      print the preferences as a property list, for defaults import
    --listen               print every gesture notification, one JSON object per line
    --test-signal <keys>   send a gesture's begin and end signals without performing it
    --render-ui <dir>      draw the windows into PNG files (development aid)
    --version              print the version
    --help                 print this
  """

let arguments = Array(CommandLine.arguments.dropFirst())

switch arguments.first {
case "--help":
  print(usage)
case "--version":
  print(BuildInfo.summary)
case "--listen":
  runListener()
case "--print-settings":
  print(SettingsReport.text(for: AppSettings()))
case "--export-settings":
  exportSettings()
case "--test-signal":
  testSignal(keys: arguments.dropFirst().first)
case "--render-ui":
  renderUI(to: arguments.dropFirst().first)
case let option? where option.hasPrefix("--"):
  // Anything else (macOS passes arguments of its own, with one dash) runs the app.
  FileHandle.standardError.write(Data("unknown option \(option)\n\(usage)\n".utf8))
  exit(2)
default:
  runApp()
}
// The command line modes are done; do not wait for anything still scheduled.
exit(0)

/// `Poltergeist --export-settings`: the preferences as an XML property list
/// on stdout, to keep with one's dotfiles; `defaults import` reads it back.
@MainActor
func exportSettings() {
  let settings = AppSettings()
  do {
    let data = try PropertyListSerialization.data(
      fromPropertyList: settings.exported(), format: .xml, options: 0)
    FileHandle.standardOutput.write(data)
  } catch {
    FileHandle.standardError.write(Data("could not export: \(error)\n".utf8))
    exit(1)
  }
  if settings.invalidGestureCount > 0 {
    FileHandle.standardError.write(
      Data(
        ("warning: \(settings.invalidGestureCount) gesture(s) could not be read; "
          + "exported as they are\n").utf8))
  }
}

/// A plain AppKit application: no Dock icon (LSUIElement), a status item,
/// and two windows hosting SwiftUI views.
@MainActor
func runApp() -> Never {
  // One copy at a time. Finder and `open` see to that themselves, but the
  // binary can also be started directly, and two copies would both move the
  // window and both send signals.
  if let identifier = Bundle.main.bundleIdentifier,
    let other = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
      .first(where: { $0.processIdentifier != getpid() })
  {
    FileHandle.standardError.write(
      Data("Poltergeist is already running (pid \(other.processIdentifier)).\n".utf8))
    exit(1)
  }
  let application = NSApplication.shared
  let delegate = AppDelegate()
  application.delegate = delegate
  application.setActivationPolicy(.accessory)
  application.run()
  exit(0)
}

/// `Poltergeist --test-signal <keys>`: emits the begin and end signals of the
/// gesture with those keys (notification and commands) for a made-up window,
/// to try out listeners and commands without performing the gesture.
@MainActor
func testSignal(keys: String?) {
  let settings = AppSettings()
  let modifiers = keys.flatMap(ModifierSet.init(string:))
  // The one that would fire: the first enabled gesture with those keys, as
  // in the engine. A disabled one only if there is no enabled one.
  let matching = settings.gestures.filter { $0.modifiers == modifiers }
  guard let gesture = matching.first(where: \.isEnabled) ?? matching.first else {
    let known = settings.gestures.map(\.keys).joined(separator: ", ")
    FileHandle.standardError.write(
      Data("usage: Poltergeist --test-signal <keys>   (configured: \(known))\n".utf8))
    exit(2)
  }
  // What the signals do is the point of this mode: show it, and fail if a
  // command did.
  let failed = Atomic<Bool>(false)
  // Line by line, so the lines on stdout and the errors on stderr come out
  // in the order they happened.
  setvbuf(stdout, nil, _IOLBF, 0)
  Trace.isWanted.store(true, ordering: .relaxed)
  Trace.setSink { line, level in
    if level == .error { failed.store(true, ordering: .relaxed) }
    // With POLTERGEIST_DEBUG the line is on stderr already.
    guard !Trace.toStandardError else { return }
    switch level {
    case .info: print(line)
    case .warning: FileHandle.standardError.write(Data("warning: \(line)\n".utf8))
    case .error: FileHandle.standardError.write(Data("error: \(line)\n".utf8))
    }
  }
  for phase in [GestureEvent.Phase.begin, .end] {
    Signals.emit(
      GestureEvent(
        phase: phase, gesture: gesture, frame: CGRect(x: 100, y: 100, width: 800, height: 600),
        processID: ProcessInfo.processInfo.processIdentifier,
        bundleIdentifier: Bundle.main.bundleIdentifier,
        windowID: 0, windowTitle: "Poltergeist test signal"))
  }
  if failed.load(ordering: .relaxed) { exit(1) }
}
