import Testing

@testable import PoltergeistCore

@Suite struct RefusalAlarmTests {
  @Test func theFirstRefusalIsReportedAndTheNextOnesAreNot() {
    var alarm = RefusalAlarm()
    let first = alarm.refused()
    let second = alarm.refused()
    let third = alarm.refused()
    #expect([first, second, third] == [true, false, false])
  }

  @Test func onceSomethingWorksTheNextRefusalIsReportedAgain() {
    // Granted again, then taken away again: that is news.
    var alarm = RefusalAlarm()
    _ = alarm.refused()
    alarm.succeeded()
    let again = alarm.refused()
    #expect(again)
  }

  @Test func successAloneChangesNothing() {
    var alarm = RefusalAlarm()
    alarm.succeeded()
    alarm.succeeded()
    let first = alarm.refused()
    #expect(first)
  }
}
