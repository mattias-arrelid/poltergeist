import CoreGraphics
import Testing

@testable import PoltergeistCore

@Suite struct GestureTrackerTests {
  let move = WindowGesture(operation: .move, modifiers: [.fn, .control])
  let resize = WindowGesture(operation: .resize, modifiers: [.fn, .control, .option])
  var gestures: [WindowGesture] { [move, resize] }

  @Test func fullGestureLifecycle() {
    var tracker = GestureTracker()
    #expect(tracker.handle(held: [], gestures: gestures, enabled: true) == [])
    #expect(tracker.handle(held: [.fn], gestures: gestures, enabled: true) == [])
    #expect(
      tracker.handle(held: move.modifiers, gestures: gestures, enabled: true) == [.begin(move)])
    #expect(tracker.active == move)
    #expect(tracker.handle(held: move.modifiers, gestures: gestures, enabled: true) == [.update])
    #expect(tracker.handle(held: [.fn], gestures: gestures, enabled: true) == [.end, .flightOver])
    #expect(tracker.active == nil)
    #expect(tracker.handle(held: [], gestures: gestures, enabled: true) == [])
  }

  @Test func keyPressesAloneNeverBeginAGesture() {
    // Pressing fn, control, option in sequence passes through the move combination.
    var tracker = GestureTracker()
    for held: ModifierSet in [[.fn], [.fn, .control], [.fn, .control, .option]] {
      #expect(
        tracker.handle(held: held, gestures: gestures, enabled: true, pointerMoved: false) == [])
    }
    #expect(tracker.active == nil)
    #expect(
      tracker.handle(held: resize.modifiers, gestures: gestures, enabled: true) == [.begin(resize)])
  }

  @Test func keyReleaseEndsImmediatelyWithoutPointerMovement() {
    var tracker = GestureTracker()
    _ = tracker.handle(held: resize.modifiers, gestures: gestures, enabled: true)
    // Releasing option leaves the move combination held: resize ends, but
    // move does not begin until the pointer moves again.
    #expect(
      tracker.handle(held: move.modifiers, gestures: gestures, enabled: true, pointerMoved: false)
        == [.end, .flightOver])
    #expect(tracker.active == nil)
    #expect(
      tracker.handle(held: move.modifiers, gestures: gestures, enabled: true) == [.begin(move)])
  }

  @Test func unrelatedKeyEventsDuringGestureAreIgnored() {
    var tracker = GestureTracker()
    _ = tracker.handle(held: move.modifiers, gestures: gestures, enabled: true)
    #expect(
      tracker.handle(held: move.modifiers, gestures: gestures, enabled: true, pointerMoved: false)
        == [])
    #expect(tracker.active == move)
  }

  @Test func extraModifierDoesNotTrigger() {
    var tracker = GestureTracker()
    let held = resize.modifiers.union(.shift)
    #expect(tracker.handle(held: held, gestures: gestures, enabled: true) == [])
  }

  @Test func addingAModifierSwitchesGesture() {
    var tracker = GestureTracker()
    _ = tracker.handle(held: move.modifiers, gestures: gestures, enabled: true)
    #expect(
      tracker.handle(held: resize.modifiers, gestures: gestures, enabled: true)
        == [.end, .beginOnSameWindow(resize)])
    #expect(tracker.active == resize)
  }

  @Test func sameOperationDifferentGesturesAreDistinct() {
    let float = WindowGesture(operation: .move, modifiers: [.fn, .shift])
    var tracker = GestureTracker()
    #expect(
      tracker.handle(held: [.fn, .shift], gestures: [move, float], enabled: true) == [.begin(float)]
    )
    #expect(
      tracker.handle(held: [.fn, .control], gestures: [move, float], enabled: true)
        == [.end, .flightOver, .begin(move)])
  }

  @Test func firstGestureWinsOnDuplicateModifiers() {
    let duplicate = WindowGesture(operation: .resize, modifiers: move.modifiers)
    var tracker = GestureTracker()
    #expect(
      tracker.handle(held: move.modifiers, gestures: [move, duplicate], enabled: true)
        == [.begin(move)])
  }

  @Test func emptyModifiersNeverFire() {
    let empty = WindowGesture(operation: .move, modifiers: [])
    var tracker = GestureTracker()
    #expect(tracker.handle(held: [], gestures: [empty], enabled: true) == [])
    #expect(tracker.active == nil)
  }

  @Test func disablingMidGestureEndsIt() {
    var tracker = GestureTracker()
    _ = tracker.handle(held: move.modifiers, gestures: gestures, enabled: true)
    #expect(
      tracker.handle(held: move.modifiers, gestures: gestures, enabled: false) == [
        .end, .flightOver,
      ])
    #expect(tracker.handle(held: move.modifiers, gestures: gestures, enabled: false) == [])
  }

  @Test func removingTheGestureMidGestureEndsIt() {
    var tracker = GestureTracker()
    _ = tracker.handle(held: move.modifiers, gestures: gestures, enabled: true)
    #expect(tracker.handle(held: move.modifiers, gestures: [resize], enabled: true) == [.end])
  }

  @Test func editingTheActiveGestureRestartsIt() {
    var tracker = GestureTracker()
    _ = tracker.handle(held: move.modifiers, gestures: gestures, enabled: true)
    var edited = move
    edited.commands = [GestureCommand(on: .begin, run: "true")]
    #expect(
      tracker.handle(held: move.modifiers, gestures: [edited, resize], enabled: true)
        == [.end, .beginOnSameWindow(edited)])
  }

  // MARK: Flights

  private static let move = WindowGesture(operation: .move, modifiers: [.fn, .control])
  private static let resize = WindowGesture(
    operation: .resize, modifiers: [.fn, .control, .option])
  private static let ratio = WindowGesture(
    operation: .resize, modifiers: [.fn, .control, .command], resizeMode: .aspectRatio)
  private static let flightGestures = [move, resize, ratio]

  private func step(_ tracker: inout GestureTracker, _ held: ModifierSet, moved: Bool = true)
    -> [GestureTracker.Action]
  {
    tracker.handle(
      held: held, gestures: Self.flightGestures, enabled: true, pointerMoved: moved)
  }

  @Test func gesturesChainOnTheSameWindowWhileTheFirstKeysStayHeld() {
    var tracker = GestureTracker()
    #expect(step(&tracker, [.fn, .control]) == [.begin(Self.move)])
    // One more key: a second gesture. Another instead: a third. And back.
    #expect(
      step(&tracker, [.fn, .control, .option]) == [.end, .beginOnSameWindow(Self.resize)])
    #expect(
      step(&tracker, [.fn, .control, .command]) == [.end, .beginOnSameWindow(Self.ratio)])
    #expect(step(&tracker, [.fn, .control]) == [.end, .beginOnSameWindow(Self.move)])
  }

  @Test func aFlightSurvivesAKeyChangeAndACombinationWithoutAGesture() {
    var tracker = GestureTracker()
    #expect(step(&tracker, [.fn, .control]) == [.begin(Self.move)])
    // The key goes down before the pointer moves again: the move ends there.
    #expect(step(&tracker, [.fn, .control, .option], moved: false) == [.end])
    #expect(step(&tracker, [.fn, .control, .option]) == [.beginOnSameWindow(Self.resize)])
    // No gesture has these keys; the flight goes on regardless.
    #expect(step(&tracker, [.fn, .control, .option, .shift]) == [.end])
    #expect(step(&tracker, [.fn, .control]) == [.beginOnSameWindow(Self.move)])
  }

  @Test func releasingOneOfTheFirstKeysEndsTheFlight() {
    var tracker = GestureTracker()
    #expect(step(&tracker, [.fn, .control, .option]) == [.begin(Self.resize)])
    // The flight began with fn+control+option. Without option it is over,
    // and what follows picks its own window.
    #expect(step(&tracker, [.fn, .control]) == [.end, .flightOver, .begin(Self.move)])
    #expect(step(&tracker, [], moved: false) == [.end, .flightOver])
    #expect(step(&tracker, [.fn, .control]) == [.begin(Self.move)])
  }

  @Test func disablingEverythingEndsTheFlight() {
    var tracker = GestureTracker()
    #expect(step(&tracker, [.fn, .control]) == [.begin(Self.move)])
    #expect(
      tracker.handle(held: [.fn, .control], gestures: Self.flightGestures, enabled: false)
        == [.end, .flightOver])
    #expect(step(&tracker, [.fn, .control]) == [.begin(Self.move)])
  }
}
