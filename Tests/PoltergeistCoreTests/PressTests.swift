import CoreGraphics
import Testing

@testable import PoltergeistCore

@Suite struct PressTests {
  let keys: ModifierSet = [.fn, .control]

  func step(
    _ tracker: inout GestureTracker, _ held: ModifierSet, button: Bool, moved: Bool,
    gestures: [WindowGesture]
  ) -> [GestureTracker.Action] {
    tracker.handle(
      held: held, gestures: gestures, enabled: true, pointerMoved: moved, pressed: button)
  }

  @Test func heldButtonGestureIsADrag() {
    let resize = WindowGesture(operation: .resize, modifiers: keys, press: .held)
    var tracker = GestureTracker()
    // Keys held and moving, but no click yet; then the press.
    #expect(step(&tracker, keys, button: false, moved: true, gestures: [resize]) == [])
    #expect(step(&tracker, keys, button: true, moved: false, gestures: [resize]) == [])
    #expect(step(&tracker, keys, button: true, moved: true, gestures: [resize]) == [.begin(resize)])
    #expect(step(&tracker, keys, button: false, moved: false, gestures: [resize]) == [.end])
  }

  @Test func virtualButtonGestureIsClickFreeForTheUser() {
    let move = WindowGesture(operation: .move, modifiers: keys, press: .virtual)
    #expect(!move.requiresPress)
    var tracker = GestureTracker()
    #expect(step(&tracker, keys, button: false, moved: true, gestures: [move]) == [.begin(move)])
    #expect(
      step(&tracker, [], button: false, moved: false, gestures: [move]) == [.end, .flightOver])
  }

  @Test func onlyOwnGesturesWithAButtonCatchThePress() {
    #expect(WindowGesture(operation: .move, modifiers: keys, press: .held).catchesPress)
    #expect(WindowGesture(operation: .resize, modifiers: keys, press: .virtual).catchesPress)
    #expect(!WindowGesture(operation: .move, modifiers: keys).catchesPress)
    // A native move's press must reach the window.
    #expect(
      !WindowGesture(operation: .nativeMove, modifiers: WindowGesture.nativeDragKeys).catchesPress)
  }

  @Test func nativeMoveIgnoresTheSetting() {
    let native = WindowGesture(
      operation: .nativeMove, modifiers: WindowGesture.nativeDragKeys, press: .virtual)
    #expect(native.press == .none)
    #expect(native.requiresPress)
  }

  @Test func clickFreeAndHeldOnTheSameKeysAreDifferentTriggers() {
    let clickFree = WindowGesture(operation: .move, modifiers: keys)
    let held = WindowGesture(operation: .resize, modifiers: keys, press: .held)
    let virtual = WindowGesture(operation: .resize, modifiers: keys, press: .virtual)
    #expect(WindowGesture.conflicts(in: [clickFree, held]).isEmpty)
    // Virtual is click-free as far as the trigger goes, so it does clash.
    #expect(WindowGesture.conflicts(in: [clickFree, virtual]) == [0: [1], 1: [0]])
  }

  @Test func roundTripsThroughPreferences() {
    let gesture = WindowGesture(operation: .resize, modifiers: keys, press: .virtual)
    #expect(gesture.preferenceValue["press"] as? String == "virtual")
    #expect(WindowGesture(preferenceValue: gesture.preferenceValue) == gesture)
    #expect(WindowGesture(operation: .move, modifiers: keys).preferenceValue["press"] == nil)
    let parsed = WindowGesture(preferenceValue: [
      "operation": "move", "modifiers": "fn", "press": "Held",
    ])
    #expect(parsed?.press == .held)
    #expect(
      WindowGesture(preferenceValue: ["operation": "move", "modifiers": "fn", "press": "left"])
        == nil)
  }

  @Test func aRealPressHandsOverToThePressGestureOnTheSameKeys() {
    // The same keys move with a virtual press and resize with a real one.
    let move = WindowGesture(operation: .move, modifiers: keys, press: .virtual)
    let resize = WindowGesture(operation: .resize, modifiers: keys, press: .held)
    let gestures = [move, resize]
    #expect(WindowGesture.conflicts(in: gestures).isEmpty)
    var tracker = GestureTracker()
    #expect(tracker.handle(held: keys, gestures: gestures, enabled: true) == [.begin(move)])
    // The user presses mid-move: the move ends, and the drag resizes.
    #expect(
      tracker.handle(
        held: keys, gestures: gestures, enabled: true, pointerMoved: false, pressed: true)
        == [.end])
    #expect(
      tracker.handle(held: keys, gestures: gestures, enabled: true, pressed: true)
        == [.beginOnSameWindow(resize)])
    // Letting go ends the resize; moving on without a press moves again.
    #expect(
      tracker.handle(
        held: keys, gestures: gestures, enabled: true, pointerMoved: false, pressed: false)
        == [.end])
    #expect(
      tracker.handle(held: keys, gestures: gestures, enabled: true) == [.beginOnSameWindow(move)])
  }

  @Test func moveThenResizeThenSymmetricResizeInOneFlight() {
    // ⌃⌘ moves with a virtual press and resizes with a real one; ⌃⌥⌘ with a
    // real press resizes around the center.
    let base: ModifierSet = [.control, .command]
    let more: ModifierSet = [.control, .option, .command]
    let move = WindowGesture(operation: .move, modifiers: base, press: .virtual)
    let resize = WindowGesture(operation: .resize, modifiers: base, press: .held)
    let symmetric = WindowGesture(
      operation: .resize, modifiers: more, resizeMode: .symmetric, press: .held)
    let gestures = [move, resize, symmetric]
    var tracker = GestureTracker()
    func step(_ held: ModifierSet, pressed: Bool, moved: Bool = true) -> [GestureTracker.Action] {
      tracker.handle(
        held: held, gestures: gestures, enabled: true, pointerMoved: moved, pressed: pressed)
    }

    #expect(step(base, pressed: false) == [.begin(move)])
    // Press mid-move: resize, on the same window.
    #expect(step(base, pressed: true) == [.end, .beginOnSameWindow(resize)])
    #expect(step(base, pressed: true) == [.update])
    // One more key, still pressing: the symmetric resize, same window.
    #expect(step(more, pressed: true, moved: false) == [.end])
    #expect(step(more, pressed: true) == [.beginOnSameWindow(symmetric)])
    // And back down again: the key, then the press.
    #expect(step(base, pressed: true) == [.end, .beginOnSameWindow(resize)])
    #expect(step(base, pressed: false, moved: false) == [.end])
    #expect(step(base, pressed: false) == [.beginOnSameWindow(move)])
    // Letting go of the keys ends the flight.
    #expect(step([], pressed: false, moved: false) == [.end, .flightOver])
    #expect(step(base, pressed: false) == [.begin(move)])
  }

  @Test func keysDuringAnOrdinaryDragStartNothing() {
    let keys: ModifierSet = [.control, .command]
    let resize = WindowGesture(operation: .resize, modifiers: keys, press: .held)
    var tracker = GestureTracker()
    // The press began without the keys: it belongs to whatever app is under it.
    #expect(tracker.handle(held: [], gestures: [resize], enabled: true, pressed: true) == [])
    #expect(tracker.handle(held: keys, gestures: [resize], enabled: true, pressed: true) == [])
  }

  @Test func releasingTheKeysEndsAPressAndHoldGesture() {
    let keys: ModifierSet = [.control, .command]
    let resize = WindowGesture(operation: .resize, modifiers: keys, press: .held)
    var tracker = GestureTracker()
    #expect(
      tracker.handle(held: keys, gestures: [resize], enabled: true, pressed: true)
        == [.begin(resize)])
    #expect(
      tracker.handle(
        held: [], gestures: [resize], enabled: true, pointerMoved: false, pressed: true)
        == [.end, .flightOver])
    // The press is still ours until it is released.
    #expect(tracker.holdsPress)
    _ = tracker.handle(
      held: [], gestures: [resize], enabled: true, pointerMoved: false, pressed: false)
    #expect(!tracker.holdsPress)
  }

  @Test func labelsSayWhichButton() {
    #expect(
      WindowGesture(operation: .move, modifiers: keys, press: .held).label
        == "move with fn+control and a press")
    #expect(
      WindowGesture(operation: .move, modifiers: keys, press: .virtual).label
        == "move with fn+control and a virtual press")
  }
}
