import CoreGraphics
import Testing

@testable import PoltergeistCore

@Suite struct NativeMoveTests {
  let native = WindowGesture(operation: .nativeMove, modifiers: WindowGesture.nativeDragKeys)
  let keys = WindowGesture.nativeDragKeys

  /// One observation: what is held, whether there is a press, whether the pointer moved.
  func step(
    _ tracker: inout GestureTracker, _ held: ModifierSet, button: Bool, moved: Bool,
    gestures: [WindowGesture]? = nil
  ) -> [GestureTracker.Action] {
    tracker.handle(
      held: held, gestures: gestures ?? [native], enabled: true, pointerMoved: moved,
      pressed: button)
  }

  @Test func fullDragLifecycle() {
    var tracker = GestureTracker()
    #expect(step(&tracker, keys, button: false, moved: true) == [])  // keys held, just moving
    #expect(step(&tracker, keys, button: true, moved: false) == [])  // press
    #expect(step(&tracker, keys, button: true, moved: true) == [.begin(native)])  // first drag
    #expect(step(&tracker, keys, button: true, moved: true) == [.update])
    #expect(step(&tracker, keys, button: false, moved: false) == [.end])  // release
    #expect(tracker.active == nil)
  }

  @Test func aClickWithoutADragIsNotAGesture() {
    var tracker = GestureTracker()
    #expect(step(&tracker, keys, button: true, moved: false) == [])
    #expect(step(&tracker, keys, button: false, moved: false) == [])
    #expect(tracker.active == nil)
  }

  @Test func releasingTheKeysMidDragDoesNotEndIt() {
    // macOS keeps dragging the window until the press ends.
    var tracker = GestureTracker()
    _ = step(&tracker, keys, button: true, moved: false)
    _ = step(&tracker, keys, button: true, moved: true)
    #expect(step(&tracker, [], button: true, moved: false) == [.flightOver])
    #expect(step(&tracker, [], button: true, moved: true) == [.update])
    #expect(step(&tracker, [], button: false, moved: false) == [.end])
  }

  @Test func keysMustBeHeldAtThePress() {
    // Pressing first and adding the keys afterwards is an ordinary drag to macOS.
    var tracker = GestureTracker()
    #expect(step(&tracker, [], button: true, moved: false) == [])
    #expect(step(&tracker, keys, button: true, moved: true) == [])
    #expect(tracker.active == nil)
  }

  @Test func otherKeysAtThePressDoNotTrigger() {
    var tracker = GestureTracker()
    _ = step(&tracker, keys.union(.shift), button: true, moved: false)
    #expect(step(&tracker, keys.union(.shift), button: true, moved: true) == [])
  }

  @Test func clickFreeGesturesDoNotFireDuringADrag() {
    let move = WindowGesture(operation: .move, modifiers: [.fn, .control])
    var tracker = GestureTracker()
    _ = step(&tracker, [.fn, .control], button: true, moved: false, gestures: [move])
    #expect(step(&tracker, [.fn, .control], button: true, moved: true, gestures: [move]) == [])
  }

  @Test func pressingTheButtonEndsAClickFreeGesture() {
    let move = WindowGesture(operation: .move, modifiers: [.fn, .control])
    var tracker = GestureTracker()
    #expect(
      step(&tracker, [.fn, .control], button: false, moved: true, gestures: [move]) == [
        .begin(move)
      ])
    #expect(
      step(&tracker, [.fn, .control], button: true, moved: false, gestures: [move]) == [.end])
  }

  @Test func clickFreeAndNativeOnTheSameKeysHandOver() {
    // Hold ⌃⌘ and move (click-free), then press and drag (native).
    let clickFree = WindowGesture(operation: .move, modifiers: keys)
    let both = [clickFree, native]
    var tracker = GestureTracker()
    #expect(step(&tracker, keys, button: false, moved: true, gestures: both) == [.begin(clickFree)])
    #expect(step(&tracker, keys, button: true, moved: false, gestures: both) == [.end])
    #expect(
      step(&tracker, keys, button: true, moved: true, gestures: both) == [
        .beginOnSameWindow(native)
      ])
    #expect(step(&tracker, keys, button: false, moved: false, gestures: both) == [.end])
    #expect(
      step(&tracker, keys, button: false, moved: true, gestures: both) == [
        .beginOnSameWindow(clickFree)
      ])
  }

  @Test func disablingMidDragEndsIt() {
    var tracker = GestureTracker()
    _ = step(&tracker, keys, button: true, moved: false)
    _ = step(&tracker, keys, button: true, moved: true)
    var disabled = native
    disabled.isEnabled = false
    #expect(step(&tracker, keys, button: true, moved: true, gestures: [disabled]) == [.end])
  }

  @Test func aSecondDragStartsAfresh() {
    var tracker = GestureTracker()
    _ = step(&tracker, keys, button: true, moved: false)
    _ = step(&tracker, keys, button: true, moved: true)
    _ = step(&tracker, keys, button: false, moved: false)
    // This time the keys are not held at the press.
    #expect(step(&tracker, [], button: true, moved: false) == [.flightOver])
    #expect(step(&tracker, [], button: true, moved: true) == [])
  }

  @Test func alwaysHasTheSystemKeys() {
    // Whatever the entry says, and even if it says nothing.
    #expect(WindowGesture(preferenceValue: ["operation": "nativeMove"])?.modifiers == keys)
    #expect(
      WindowGesture(preferenceValue: ["operation": "NativeMove", "modifiers": "fn+shift"])?
        .modifiers
        == keys)
    let stored = native.preferenceValue
    #expect(stored["operation"] as? String == "nativeMove")
    #expect(WindowGesture(preferenceValue: stored) == native)
  }

  @Test func describesItselfWithThePress() {
    #expect(native.requiresPress)
    #expect(native.label == "nativeMove with control+command and a press")
    #expect(!WindowGesture(operation: .move, modifiers: keys).requiresPress)
  }

  @Test func sameKeysWithAndWithoutTheButtonDoNotClash() {
    let clickFree = WindowGesture(operation: .move, modifiers: keys)
    #expect(WindowGesture.conflicts(in: [clickFree, native]).isEmpty)
    #expect(WindowGesture.conflicts(in: [native, native]) == [0: [1], 1: [0]])
  }

  @Test func onlyClickFreeGesturesAreWarnedAboutTheNativeKeys() {
    #expect(WindowGesture(operation: .resize, modifiers: keys).usesNativeDragKeys)
    #expect(!native.usesNativeDragKeys)
  }
}

/// The rules of a native move hold however a gesture comes to be one.
@Suite struct NativeMoveRulesTests {
  @Test func turningAGestureIntoANativeMoveDropsWhatItCannotHave() {
    var gesture = WindowGesture(operation: .move, modifiers: [.fn, .shift], press: .virtual)
    #expect(gesture.bringsToFront)
    gesture.operation = .nativeMove
    #expect(gesture == WindowGesture(operation: .nativeMove, modifiers: []))
    #expect(gesture.modifiers == WindowGesture.nativeDragKeys)
    #expect(gesture.press == .none)
    #expect(!gesture.bringsToFront)
  }

  @Test func aNativeMoveCannotBeGivenWhatItCannotHave() {
    var gesture = WindowGesture(operation: .nativeMove, modifiers: [])
    gesture.modifiers = [.fn]
    gesture.press = .virtual
    gesture.bringsToFront = true
    #expect(gesture == WindowGesture(operation: .nativeMove, modifiers: []))
  }

  /// Otherwise the settings window and the preferences disagree about a
  /// gesture until the next reload.
  @Test func whatIsWrittenReadsBackAsTheSameGesture() throws {
    var gesture = WindowGesture(operation: .resize, modifiers: [.option], press: .held)
    gesture.operation = .nativeMove
    #expect(try #require(WindowGesture(preferenceValue: gesture.preferenceValue)) == gesture)
  }

  @Test func turningItBackKeepsTheKeysAndStartsWithoutAPress() {
    var gesture = WindowGesture(operation: .move, modifiers: [.fn], press: .held)
    gesture.operation = .nativeMove
    gesture.operation = .move
    #expect(gesture == WindowGesture(operation: .move, modifiers: WindowGesture.nativeDragKeys))
  }
}
