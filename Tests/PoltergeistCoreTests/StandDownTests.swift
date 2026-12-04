import Testing

@testable import PoltergeistCore

@Suite struct StandDownTests {
  private static let keys: ModifierSet = [.control, .command]

  /// A stand-down and a clock that starts at 0, asked at `milliseconds`.
  private struct Session {
    var standDown = StandDown()
    let start = ContinuousClock.now

    mutating func ask(
      believed: ModifierSet = keys, reported: ModifierSet = [], at milliseconds: Int
    ) -> Bool {
      standDown.shouldStandDown(
        believed: believed, reported: reported, at: start + .milliseconds(milliseconds))
    }
  }

  @Test func noKeysReportedForLongEnoughIsBelieved() {
    var session = Session()
    let answers = [session.ask(at: 0), session.ask(at: 900), session.ask(at: 1100)]
    #expect(answers == [false, false, true])
  }

  @Test func aKeyReportedInBetweenStartsTheWaitAgain() {
    var session = Session()
    let answers = [
      session.ask(at: 0), session.ask(reported: [.control], at: 900), session.ask(at: 1100),
      session.ask(at: 2200),
    ]
    #expect(answers == [false, false, false, true])
  }

  @Test func nothingBelievedIsNothingToStandDownFrom() {
    var session = Session()
    let answers = [session.ask(believed: [], at: 0), session.ask(believed: [], at: 5000)]
    #expect(answers == [false, false])
  }

  @Test func aResetStartsTheWaitAgain() {
    var session = Session()
    let first = session.ask(at: 0)
    session.standDown.reset()
    let second = session.ask(at: 1100)
    #expect(!first && !second)
  }
}
