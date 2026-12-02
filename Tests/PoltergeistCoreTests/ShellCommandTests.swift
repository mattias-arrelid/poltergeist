import Darwin
import Foundation
import Testing

@testable import PoltergeistCore

@Suite struct ShellCommandTests {
  private func run(
    _ command: String, environment: [String: String] = [:], timeout: TimeInterval = 5
  ) -> ShellCommand.Result {
    var environment = environment
    environment["PATH"] = "/usr/bin:/bin"
    return ShellCommand.run(command, environment: environment, timeout: timeout)
  }

  /// Whether the process is gone, giving the system a moment to collect it.
  private func isGone(_ pid: pid_t) -> Bool {
    for _ in 0..<200 {
      if kill(pid, 0) == -1, errno == ESRCH { return true }
      usleep(10_000)
    }
    return false
  }

  @Test func reportsTheExitStatus() {
    #expect(run("true").outcome == .exited(0))
    #expect(run("true").succeeded)
    #expect(run("exit 3").outcome == .exited(3))
    #expect(!run("exit 3").succeeded)
    #expect(run("kill -9 $$").outcome == .signalled(SIGKILL))
  }

  @Test func passesTheEnvironment() {
    let result = run(
      #"test "$POLTERGEIST_PHASE" = begin"#, environment: ["POLTERGEIST_PHASE": "begin"])
    #expect(result.outcome == .exited(0))
  }

  @Test func keepsWhatTheCommandComplainsAbout() {
    let result = run("echo ' no such window ' >&2; exit 1")
    #expect(result.outcome == .exited(1))
    #expect(result.errorOutput == "no such window")
  }

  @Test func aCommandThatIsNotThereIsAnExitStatusOfTheShell() {
    let result = run("/no/such/program")
    #expect(result.outcome == .exited(127))
    #expect(result.errorOutput.contains("/no/such/program"))
  }

  /// More than a pipe holds (64 KB): the command must not stall on it.
  @Test func aLotOfErrorOutputDoesNotStallTheCommand() {
    let result = run("yes complaint | head -c 300000 >&2; exit 4")
    #expect(result.outcome == .exited(4))
    #expect(result.errorOutput.hasPrefix("complaint\ncomplaint"))
    #expect(result.errorOutput.utf8.count <= ShellCommand.errorOutputLimit)
  }

  /// The background program keeps stderr open long after the shell is done.
  @Test func aProgramLeftInTheBackgroundIsNotWaitedFor() {
    let result = run("sleep 3 & echo started >&2")
    #expect(result.outcome == .exited(0))
    #expect(result.errorOutput == "started")
    #expect(result.duration < 2)
  }

  @Test func aCommandThatTakesTooLongIsKilledWithEverythingItStarted() throws {
    let result = run("sleep 30 & echo $! >&2; wait", timeout: 0.3)
    #expect(result.outcome == .timedOut)
    #expect(result.duration < 2)
    let child = try #require(pid_t(result.errorOutput))
    #expect(isGone(child))
  }

  @Test func aCommandThatIgnoresTheRequestToEndIsKilledAnyway() throws {
    let result = run("trap '' TERM; sleep 30 & echo $! >&2; wait", timeout: 0.3)
    #expect(result.outcome == .timedOut)
    #expect(result.duration < 3)
    let child = try #require(pid_t(result.errorOutput))
    #expect(isGone(child))
  }

  @Test func aCommandThatWritesWithoutPauseStillTimesOut() {
    let result = run("yes >&2", timeout: 0.3)
    #expect(result.outcome == .timedOut)
    #expect(result.duration < 3)
  }
}
