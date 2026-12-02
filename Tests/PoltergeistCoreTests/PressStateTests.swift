import Testing

@testable import PoltergeistCore

@Suite struct PressStateTests {
  /// A virtual press that was posted and has come back as an event.
  private func heldVirtualPress() -> PressState {
    var press = PressState()
    press.wantVirtual()
    press.virtualPosted()
    press.observe(.virtualPress)
    return press
  }

  @Test func withoutAVirtualPressTheSystemIsBelieved() {
    let press = PressState()
    #expect(press.userIsPressing(systemReportsPress: true))
    #expect(!press.userIsPressing(systemReportsPress: false))
  }

  @Test func theVirtualPressIsNotTheUserPressing() {
    let press = heldVirtualPress()
    // The system says yes — because of us.
    #expect(!press.userIsPressing(systemReportsPress: true))
  }

  @Test func aVirtualPressWaitsUntilItIsPosted() {
    var press = PressState()
    press.wantVirtual()
    #expect(press.virtual == .pending)
    #expect(press.endVirtual() == .neverStarted)
    #expect(press.virtual == .none)
    #expect(press.endVirtual() == .nothing)
  }

  @Test func aDragDuringTheVirtualPressIsARealPress() {
    var press = heldVirtualPress()
    press.observe(.drag)
    #expect(press.userIsPressing(systemReportsPress: true))
    // The user's press takes over: no release is posted.
    #expect(press.endVirtual() == .handedOver)
  }

  @Test func aDragFromBeforeTheVirtualPressIsIgnored() {
    var press = PressState()
    press.wantVirtual()
    press.virtualPosted()
    // Still on its way from a real press that has since ended.
    press.observe(.drag)
    #expect(!press.userIsPressing(systemReportsPress: true))
    #expect(press.endVirtual() == .release)
  }

  @Test func aReleaseEndsTheRealPress() {
    var press = heldVirtualPress()
    press.observe(.drag)
    press.observe(.release)
    #expect(!press.userIsPressing(systemReportsPress: true))
    #expect(press.endVirtual() == .release)
  }

  @Test func eachVirtualPressStartsAfresh() {
    var press = heldVirtualPress()
    press.observe(.drag)
    #expect(press.endVirtual() == .handedOver)
    // The next one: nothing is carried over from the last.
    press.wantVirtual()
    press.virtualPosted()
    #expect(!press.userIsPressing(systemReportsPress: true))
    press.observe(.drag)
    #expect(!press.userIsPressing(systemReportsPress: true))
    press.observe(.virtualPress)
    press.observe(.drag)
    #expect(press.userIsPressing(systemReportsPress: true))
  }
}
