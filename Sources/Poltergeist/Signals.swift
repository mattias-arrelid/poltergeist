import Foundation
import PoltergeistCore

/// Tells the outside world that a gesture began or ended.
enum Signals {
  /// How long one command may run before it is killed. Commands for `begin`
  /// delay the gesture for as long as they run, so this is deliberately short.
  static let commandTimeout: TimeInterval = 3

  /// GUI applications get a bare `PATH`; add the places Homebrew installs to
  /// so commands like `aerospace` resolve without absolute paths.
  private static let extraPath = ["/opt/homebrew/bin", "/usr/local/bin"]

  /// Posts the distributed notification, then runs the gesture's commands for
  /// this phase and waits for them.
  static func emit(_ event: GestureEvent) {
    trace(
      "\(event.phase.rawValue) \(event.gesture.label): "
        + event.fields.sorted { $0.key < $1.key }
        .filter { !["phase", "operation", "modifiers"].contains($0.key) }
        .map { "\($0.key)=\($0.value)" }.joined(separator: " "))
    DistributedNotificationCenter.default().postNotificationName(
      Notification.Name(GestureEvent.notificationName),
      object: event.gesture.keys,
      userInfo: event.notificationFields,
      deliverImmediately: true
    )
    // One after the other, in the order the user listed them: a later
    // command may rely on what an earlier one did.
    for command in event.gesture.commands(on: event.phase) {
      run(command, for: event)
    }
  }

  private static func run(_ command: String, for event: GestureEvent) {
    let extra = event.environment
    var environment = ProcessInfo.processInfo.environment
    let path = environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
    environment["PATH"] = (extraPath + [path]).joined(separator: ":")
    environment.merge(extra) { _, new in new }

    let result = ShellCommand.run(command, environment: environment, timeout: commandTimeout)
    let milliseconds = Int(result.duration * 1000)
    let outcome =
      switch result.outcome {
      case .exited(let status): "exit \(status) in \(milliseconds) ms"
      case .signalled(let signal): "ended by signal \(signal) after \(milliseconds) ms"
      case .timedOut: "killed after \(Int(commandTimeout)) s"
      case .couldNotRun(let reason): "could not run: \(reason)"
      }
    // What the command complains about is the first thing one wants to see
    // when a hook does not work.
    var line = "$ \(command)\n  \(outcome)"
    if !result.errorOutput.isEmpty { line += "\n  \(result.errorOutput)" }
    guard !result.succeeded else { return trace(line) }
    // An error may be read long after, with none of the lines around it:
    // say which gesture it belongs to.
    traceError(line + "\n  on \(event.phase.rawValue) of \(event.gesture.label)")
  }
}

/// `Poltergeist --listen`: prints every gesture notification as one JSON object
/// per line, for scripting and debugging.
func runListener() -> Never {
  setvbuf(stdout, nil, _IOLBF, 0)
  let observer = DistributedNotificationCenter.default().addObserver(
    forName: Notification.Name(GestureEvent.notificationName),
    object: nil,
    queue: .main
  ) { notification in
    let fields = notification.userInfo as? [String: String] ?? [:]
    if let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]),
      let line = String(data: data, encoding: .utf8)
    {
      print(line)
    }
  }
  withExtendedLifetime(observer) {
    RunLoop.main.run()
  }
  exit(0)
}
