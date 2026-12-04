import Foundation
import Synchronization
import os

/// A running commentary on what the app is doing: gestures, signals, commands,
/// preference reloads. Goes to stderr when `POLTERGEIST_DEBUG` is set, and to the
/// inspector window while it is open.
///
/// There are two levels. The normal one says what happened. The detailed one
/// adds how the app came to its decisions — every input and state change —
/// and is switched on in the inspector, or with `POLTERGEIST_DEBUG=2`.
/// How much a log line matters.
enum LogLevel: Sendable {
  /// What happened.
  case info
  /// Something that did not work, which the user cannot fix in Poltergeist:
  /// an application that did not answer. Shown in orange.
  case warning
  /// Something the user set up that went wrong: a command that failed, a
  /// gesture refused for want of the permission. Shown in red, and counted
  /// until the inspector is opened.
  case error
}

enum Trace {
  private static let debugLevel = ProcessInfo.processInfo.environment["POLTERGEIST_DEBUG"]
  static let toStandardError = debugLevel != nil
  static let isDetailed = Atomic<Bool>(debugLevel == "2")

  /// Where lines go in the app: the inspector. Warnings and errors always;
  /// the other lines only while `isWanted`.
  private static let sink = Mutex<(@Sendable (_ text: String, _ level: LogLevel) -> Void)?>(nil)

  /// Whether the sink wants every line, not only errors: while the inspector
  /// is open. A message is evaluated only while its line goes somewhere.
  static let isWanted = Atomic<Bool>(false)

  /// Whether the log also goes to the macOS unified log (Console,
  /// `log stream`). Never by default, and never remembered from one launch
  /// to the next: the lines carry window titles and the user's commands, and
  /// the unified log is kept by the system and handed on in diagnostic
  /// reports. Switched on in the inspector, by someone who has read that.
  static let isSystemLogged = Atomic<Bool>(false)
  private static let logger = Logger(subsystem: "com.arrelid.poltergeist", category: "trace")

  /// Set once, for as long as the app runs: warnings and errors are kept for
  /// the inspector while it is closed.
  static func setSink(_ newSink: @escaping @Sendable (_ text: String, _ level: LogLevel) -> Void) {
    sink.withLock { $0 = newSink }
  }

  /// A warning or an error: always to the sink, whether or not it wants
  /// every line.
  fileprivate static func emitAlways(_ text: String, level: LogLevel) {
    write(text, level: level == .error ? .error : .default)
    sink.withLock { $0 }?(text, level)
  }

  fileprivate static func emit(detail: Bool, _ message: () -> String) {
    if detail, !isDetailed.load(ordering: .relaxed) { return }
    let toSink = isWanted.load(ordering: .relaxed)
    guard toStandardError || toSink || isSystemLogged.load(ordering: .relaxed) else { return }
    let text = message()
    write(text, level: detail ? .debug : .info)
    if toSink { sink.withLock { $0 }?(text, .info) }
  }

  /// To stderr and the system log, where they are on.
  private static func write(_ text: String, level: OSLogType) {
    if isSystemLogged.load(ordering: .relaxed) {
      // Public, or the system log would show "<private>" in place of every
      // line; that it is not private is why this is opt-in.
      logger.log(level: level, "\(text, privacy: .public)")
    }
    if toStandardError {
      FileHandle.standardError.write(Data("poltergeist: \(text)\n".utf8))
    }
  }
}

/// The message is evaluated only while the log goes somewhere, so it must
/// not do anything: compute what it reports first, then trace the result.
func trace(_ message: @autoclosure () -> String) {
  Trace.emit(detail: false, message)
}

/// A line for the detailed level only.
func traceDetail(_ message: @autoclosure () -> String) {
  Trace.emit(detail: true, message)
}

/// Something went wrong that the user set up and will want to know about: a
/// command that failed, or a gesture macOS refused for want of the
/// permission. Logged whether or not the inspector is open, and
/// marked as an error there.
func traceError(_ message: String) {
  Trace.emitAlways(message, level: .error)
}

/// Something did not work that the user cannot fix in Poltergeist, but will
/// want to know about: an application that did not answer. Logged whether
/// or not the inspector is open, and marked there, but not counted as an
/// error on the menu bar icon.
func traceWarning(_ message: String) {
  Trace.emitAlways(message, level: .warning)
}
