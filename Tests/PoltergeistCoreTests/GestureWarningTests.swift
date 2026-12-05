import Testing

@testable import PoltergeistCore

@Suite struct GestureWarningTests {
  let move = WindowGesture(operation: .move, modifiers: [.fn])

  @Test func aGestureWithoutKeysSaysSoRatherThanThatItClashes() {
    let none = WindowGesture(operation: .move, modifiers: [])
    #expect(GestureWarning.of(none, hasClash: true, isNativeDragOn: false) == [.noKeys])
    #expect(GestureWarning.of(move, hasClash: true, isNativeDragOn: false) == [.clash])
  }

  @Test func nativeDraggingSettlesWhatItCauses() {
    let native = WindowGesture(operation: .nativeMove, modifiers: [])
    let off = GestureWarning.of(native, hasClash: false, isNativeDragOn: false)
    #expect(off == [.nativeDragOff])
    #expect(off.map(\.turnsNativeDrag) == [true])
    let onDragKeys = WindowGesture(operation: .move, modifiers: [.control, .command])
    let on = GestureWarning.of(onDragKeys, hasClash: false, isNativeDragOn: true)
    #expect(on == [.nativeDragKeys])
    #expect(on.map(\.turnsNativeDrag) == [false])
  }

  @Test func aGestureThatIsOffNeedsNothing() {
    var off = WindowGesture(operation: .move, modifiers: [])
    off.isEnabled = false
    #expect(GestureWarning.of(off, hasClash: true, isNativeDragOn: true).isEmpty)
  }
}
