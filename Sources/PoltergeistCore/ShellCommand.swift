import Darwin
import Foundation

/// Runs one shell command and waits for it, but never longer than a timeout.
///
/// The caller is held up for exactly as long as the shell runs, whatever the
/// command does besides:
///
/// - What it writes to stderr is read while it runs, so a talkative command
///   is not stalled by a full pipe. Only the beginning is kept.
/// - A program it leaves running in the background (`something &`) keeps the
///   pipe open; that is not waited for.
/// - On a timeout everything the command started is killed, not just the
///   shell: the command runs in a process group of its own.
public enum ShellCommand {
  public struct Result: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
      case exited(Int32)
      case signalled(Int32)
      /// It ran into the timeout and was killed.
      case timedOut
      case couldNotRun(String)
    }

    public var outcome: Outcome
    /// The beginning of what the command wrote to stderr, trimmed.
    public var errorOutput: String
    public var duration: TimeInterval

    public var succeeded: Bool { outcome == .exited(0) }
  }

  /// How much of stderr is kept, in bytes.
  public static let errorOutputLimit = 2000

  /// How long a command that timed out gets to end by itself after SIGTERM,
  /// before SIGKILL.
  static let killGrace: Duration = .milliseconds(500)

  /// How often a shell that cannot be watched is looked at instead.
  static let pollInterval: Duration = .milliseconds(10)

  /// - Parameter watching: false to look at the shell every `pollInterval`
  ///   rather than be told when it exits, as when it cannot be watched. For
  ///   tests.
  public static func run(
    _ command: String, environment: [String: String], timeout: TimeInterval,
    watching: Bool = true
  ) -> Result {
    let started = ContinuousClock.now
    func result(_ outcome: Result.Outcome, _ output: [UInt8] = []) -> Result {
      let elapsed = (ContinuousClock.now - started).components
      return Result(
        outcome: outcome,
        errorOutput: String(decoding: output, as: UTF8.self)
          .trimmingCharacters(in: .whitespacesAndNewlines),
        duration: TimeInterval(elapsed.seconds) + TimeInterval(elapsed.attoseconds) / 1e18)
    }

    var ends: [Int32] = [-1, -1]
    guard pipe(&ends) == 0 else { return result(.couldNotRun(String(cString: strerror(errno)))) }
    let (readEnd, writeEnd) = (ends[0], ends[1])
    defer { close(readEnd) }
    // Reads take what is there and return: nothing here may block on the pipe.
    _ = fcntl(readEnd, F_SETFL, O_NONBLOCK)

    var pid: pid_t = 0
    let spawnError = spawn(command, environment: environment, errorOutput: writeEnd, pid: &pid)
    close(writeEnd)
    guard spawnError == 0 else {
      return result(.couldNotRun(String(cString: strerror(spawnError))))
    }

    var status: Int32 = 0
    var isCollected = false
    /// Whether the shell has exited; collects it if it has.
    func collect() -> Bool {
      isCollected = isCollected || waitpid(pid, &status, WNOHANG) == pid
      return isCollected
    }

    let queue = watching ? kqueue() : -1
    defer { if queue >= 0 { close(queue) } }
    // Told when the shell exits, or else looking every `pollInterval`: if
    // there is no kqueue to be told with, or the shell is already gone.
    let isWatched = queue >= 0 && watch(queue, UInt(pid), EVFILT_PROC, NOTE_EXIT)
    if isWatched { _ = watch(queue, UInt(readEnd), EVFILT_READ) }
    var exited = !isWatched && collect()
    var output: [UInt8] = []

    /// Reads stderr until the shell exits. False if `deadline` came first.
    func waitForExit(until deadline: ContinuousClock.Instant) -> Bool {
      while !exited {
        let remaining = deadline - .now
        guard remaining > .zero else { return false }
        guard isWatched else {
          _ = drain(readEnd, into: &output)
          let (seconds, attoseconds) = min(remaining, pollInterval).components
          var pause = timespec(tv_sec: Int(seconds), tv_nsec: Int(attoseconds / 1_000_000_000))
          nanosleep(&pause, nil)
          exited = collect()
          continue
        }
        switch nextEvent(queue, within: remaining) {
        case .some(Int16(EVFILT_PROC)):
          exited = true
        case .some(Int16(EVFILT_READ)):
          // At the end of the file the filter would fire for ever.
          if drain(readEnd, into: &output) { unwatch(queue, UInt(readEnd), EVFILT_READ) }
        default:
          break  // Timed out or interrupted: the loop looks at the clock.
        }
      }
      return true
    }

    let timedOut = !waitForExit(until: started + .seconds(timeout))
    if timedOut {
      // The group, not the process: whatever the shell started goes too.
      kill(-pid, SIGTERM)
      _ = waitForExit(until: .now + killGrace)
      kill(-pid, SIGKILL)
    }
    // Exited by now: either the shell did, or it was killed.
    if !isCollected { while waitpid(pid, &status, 0) == -1, errno == EINTR {} }
    _ = drain(readEnd, into: &output)

    if timedOut { return result(.timedOut, output) }
    let signal = WaitStatus.terminationSignal(status)
    return result(
      signal == 0 ? .exited(WaitStatus.exitStatus(status)) : .signalled(signal), output)
  }

  /// How `<sys/wait.h>` reads a wait status, with macros Swift does not
  /// import: `_WSTATUS` and `WTERMSIG` (the low seven bits), `WEXITSTATUS`
  /// (the next eight). Without `WUNTRACED`, a shell we wait for has exited or
  /// was ended by a signal; it is never reported stopped.
  enum WaitStatus {
    /// The signal that ended the process; 0 if it exited.
    static func terminationSignal(_ status: Int32) -> Int32 { status & 0o177 }
    /// The status the process exited with.
    static func exitStatus(_ status: Int32) -> Int32 { (status >> 8) & 0xff }
  }

  // MARK: Spawning

  /// Starts `/bin/sh -c command` with stdin and stdout on `/dev/null`, stderr
  /// on `errorOutput`, no other descriptor of ours, default signal handling
  /// and a process group of its own. Returns an errno value, 0 for success.
  private static func spawn(
    _ command: String, environment: [String: String], errorOutput: Int32, pid: inout pid_t
  ) -> Int32 {
    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
    posix_spawn_file_actions_adddup2(&actions, errorOutput, 2)

    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    // Signals we ignore or block would stay ignored or blocked in the
    // command. (SIGKILL and SIGSTOP cannot be set and are an error to name.)
    var catchable = sigset_t()
    sigemptyset(&catchable)
    for signal in 1..<NSIG where signal != SIGKILL && signal != SIGSTOP {
      sigaddset(&catchable, signal)
    }
    var none = sigset_t()
    sigemptyset(&none)
    posix_spawnattr_setsigdefault(&attributes, &catchable)
    posix_spawnattr_setsigmask(&attributes, &none)
    posix_spawnattr_setpgroup(&attributes, 0)
    posix_spawnattr_setflags(
      &attributes,
      Int16(
        POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
          | POSIX_SPAWN_CLOEXEC_DEFAULT))

    // The words are typed for Swift 6.2, which CodeQL builds with (see
    // codeql.yml): without it, it takes them for C strings, not Strings.
    let words: [String] = ["/bin/sh", "-c", command]
    let arguments = words.map { strdup($0) } + [nil]
    let variables = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer { for pointer in arguments + variables { free(pointer) } }
    return posix_spawn(&pid, "/bin/sh", &actions, &attributes, arguments, variables)
  }

  // MARK: Waiting

  private static func watch(_ queue: Int32, _ ident: UInt, _ filter: Int32, _ fflags: UInt32 = 0)
    -> Bool
  {
    change(queue, ident, filter, EV_ADD, fflags)
  }

  private static func unwatch(_ queue: Int32, _ ident: UInt, _ filter: Int32) {
    _ = change(queue, ident, filter, EV_DELETE, 0)
  }

  private static func change(
    _ queue: Int32, _ ident: UInt, _ filter: Int32, _ flags: Int32, _ fflags: UInt32
  ) -> Bool {
    var change = Darwin.kevent(
      ident: ident, filter: Int16(filter), flags: UInt16(flags), fflags: fflags, data: 0,
      udata: nil)
    return kevent(queue, &change, 1, nil, 0, nil) == 0
  }

  /// The filter of the next event, or nil if none came in time (or the wait
  /// was interrupted).
  private static func nextEvent(_ queue: Int32, within duration: Duration) -> Int16? {
    let (seconds, attoseconds) = duration.components
    var timeout = timespec(tv_sec: Int(seconds), tv_nsec: Int(attoseconds / 1_000_000_000))
    var event = Darwin.kevent()
    return kevent(queue, nil, 0, &event, 1, &timeout) == 1 ? event.filter : nil
  }

  /// Takes what the pipe has right now, keeping it while there is room.
  /// Returns whether the pipe is at its end. Bounded, so a command that
  /// writes without pause cannot keep the caller from looking at the clock.
  private static func drain(_ descriptor: Int32, into output: inout [UInt8]) -> Bool {
    var buffer = [UInt8](repeating: 0, count: 4096)
    for _ in 0..<64 {
      let count = read(descriptor, &buffer, buffer.count)
      if count > 0 {
        output.append(contentsOf: buffer[..<min(count, errorOutputLimit - output.count)])
      } else if count == 0 {
        return true
      } else if errno != EINTR {
        return false  // Nothing more for now.
      }
    }
    return false
  }
}
