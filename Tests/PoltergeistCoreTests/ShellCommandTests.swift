import Darwin
import Foundation
import Testing

@testable import PoltergeistCore

@Suite struct ShellCommandTests {
  /// Every test runs twice: told when the shell exits, and looking at it
  /// every so often, as when it cannot be watched.
  private static let ways = [true, false]

  private func run(
    _ watching: Bool, _ command: String, environment: [String: String] = [:],
    timeout: TimeInterval = 5
  ) -> ShellCommand.Result {
    var environment = environment
    environment["PATH"] = "/usr/bin:/bin"
    return ShellCommand.run(
      command, environment: environment, timeout: timeout, watching: watching)
  }

  /// Whether the process is gone, giving the system a moment to collect it.
  private func isGone(_ pid: pid_t) -> Bool {
    for _ in 0..<200 {
      if kill(pid, 0) == -1, errno == ESRCH { return true }
      usleep(10_000)
    }
    return false
  }

  @Test(arguments: ways) func reportsTheExitStatus(watching: Bool) {
    #expect(run(watching, "true").outcome == .exited(0))
    #expect(run(watching, "true").succeeded)
    #expect(run(watching, "exit 3").outcome == .exited(3))
    #expect(!run(watching, "exit 3").succeeded)
    #expect(run(watching, "kill -9 $$").outcome == .signalled(SIGKILL))
  }

  @Test(arguments: ways) func passesTheEnvironment(watching: Bool) {
    let result = run(
      watching,
      #"test "$POLTERGEIST_PHASE" = begin"#, environment: ["POLTERGEIST_PHASE": "begin"])
    #expect(result.outcome == .exited(0))
  }

  @Test(arguments: ways) func keepsWhatTheCommandComplainsAbout(watching: Bool) {
    let result = run(watching, "echo ' no such window ' >&2; exit 1")
    #expect(result.outcome == .exited(1))
    #expect(result.errorOutput == "no such window")
  }

  @Test(arguments: ways) func aCommandThatIsNotThereIsAnExitStatusOfTheShell(watching: Bool) {
    let result = run(watching, "/no/such/program")
    #expect(result.outcome == .exited(127))
    #expect(result.errorOutput.contains("/no/such/program"))
  }

  /// More than a pipe holds (64 KB): the command must not stall on it.
  @Test(arguments: ways) func aLotOfErrorOutputDoesNotStallTheCommand(watching: Bool) {
    let result = run(watching, "yes complaint | head -c 300000 >&2; exit 4")
    #expect(result.outcome == .exited(4))
    #expect(result.errorOutput.hasPrefix("complaint\ncomplaint"))
    #expect(result.errorOutput.utf8.count <= ShellCommand.errorOutputLimit)
  }

  /// The background program keeps stderr open long after the shell is done.
  @Test(arguments: ways) func aProgramLeftInTheBackgroundIsNotWaitedFor(watching: Bool) {
    let result = run(watching, "sleep 3 & echo started >&2")
    #expect(result.outcome == .exited(0))
    #expect(result.errorOutput == "started")
    #expect(result.duration < 2)
  }

  @Test(arguments: ways) func aCommandThatTakesTooLongIsKilledWithEverythingItStarted(
    watching: Bool
  ) throws {
    let result = run(watching, "sleep 30 & echo $! >&2; wait", timeout: 0.3)
    #expect(result.outcome == .timedOut)
    #expect(result.duration < 2)
    let child = try #require(pid_t(result.errorOutput))
    #expect(isGone(child))
  }

  @Test(arguments: ways) func aCommandThatIgnoresTheRequestToEndIsKilledAnyway(watching: Bool)
    throws
  {
    let result = run(watching, "trap '' TERM; sleep 30 & echo $! >&2; wait", timeout: 0.3)
    #expect(result.outcome == .timedOut)
    #expect(result.duration < 3)
    let child = try #require(pid_t(result.errorOutput))
    #expect(isGone(child))
  }

  @Test(arguments: ways) func aCommandThatWritesWithoutPauseStillTimesOut(watching: Bool) {
    let result = run(watching, "yes >&2", timeout: 0.3)
    #expect(result.outcome == .timedOut)
    #expect(result.duration < 3)
  }
}
