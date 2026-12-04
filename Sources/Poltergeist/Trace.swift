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
enum Trace {
  private static let debugLevel = ProcessInfo.processInfo.environment["POLTERGEIST_DEBUG"]
  private static let toStandardError = debugLevel != nil
  static let isDetailed = Atomic<Bool>(debugLevel == "2")
  private static let sink = Mutex<(@Sendable (String) -> Void)?>(nil)

  /// Whether the log also goes to the macOS unified log (Console,
  /// `log stream`). Never by default, and never remembered from one launch
  /// to the next: the lines carry window titles and the user's commands, and
  /// the unified log is kept by the system and handed on in diagnostic
  /// reports. Switched on in the inspector, by someone who has read that.
  static let isSystemLogged = Atomic<Bool>(false)
  private static let logger = Logger(subsystem: "com.arrelid.poltergeist", category: "trace")

  private static let errorSink = Mutex<(@Sendable (String) -> Void)?>(nil)

  static func setSink(_ newSink: (@Sendable (String) -> Void)?) {
    sink.withLock { $0 = newSink }
  }

  /// Where errors go. Unlike the other sink this one stays for as long as
  /// the app runs: an error is kept for the inspector while it is closed.
  static func setErrorSink(_ newSink: (@Sendable (String) -> Void)?) {
    errorSink.withLock { $0 = newSink }
  }

  fileprivate static func emitError(_ text: String) {
    if toStandardError {
      FileHandle.standardError.write(Data("poltergeist: \(text)\n".utf8))
    }
    if isSystemLogged.load(ordering: .relaxed) {
      logger.error("\(text, privacy: .public)")
    }
    errorSink.withLock { $0 }?(text)
  }

  fileprivate static func emit(detail: Bool, _ message: () -> String) {
    if detail, !isDetailed.load(ordering: .relaxed) { return }
    let sink = sink.withLock { $0 }
    let toSystemLog = isSystemLogged.load(ordering: .relaxed)
    guard toStandardError || sink != nil || toSystemLog else { return }
    let text = message()
    if toSystemLog {
      // Public, or the system log would show "<private>" in place of every
      // line; that it is not private is why this is opt-in.
      logger.log(level: detail ? .debug : .info, "\(text, privacy: .public)")
    }
    if toStandardError {
      FileHandle.standardError.write(Data("poltergeist: \(text)\n".utf8))
    }
    sink?(text)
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
  Trace.emitError(message)
}
