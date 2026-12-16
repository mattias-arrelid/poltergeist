import Testing

@testable import PoltergeistCore

/// Whole sequences of observations, as the app sees them, and what the
/// engine makes of each. Several are taken from logs of real sessions.
@Suite struct GestureEngineTests {
  private static let keys: ModifierSet = [.control, .command]
  private static let more: ModifierSet = [.control, .option, .command]
  private static let move = WindowGesture(operation: .move, modifiers: keys, press: .virtual)
  private static let resize = WindowGesture(operation: .resize, modifiers: keys, press: .held)
  private static let symmetric = WindowGesture(
    operation: .resize, modifiers: more, resizeMode: .symmetric, press: .held)
  private static let plainMove = WindowGesture(operation: .move, modifiers: [.fn, .control])
  private static let native = WindowGesture(operation: .nativeMove, modifiers: keys)

  /// An engine together with the "system" it would be running in: the keys
  /// held, and whether the system reports a press.
  private struct Session {
    var engine = GestureEngine()
    var gestures: [WindowGesture]
    var held: ModifierSet = []
    /// The user's finger.
    var realPress = false
    /// Whether the shield would catch a virtual press right now.
    var shieldCatches = true

    var systemReportsPress: Bool { realPress || engine.press.virtual == .down }

    mutating func feed(_ input: GestureEngine.Input) -> [GestureEngine.Effect] {
      let effects = engine.handle(
        input, held: held, systemReportsPress: systemReportsPress, gestures: gestures,
        enabled: true)
      // What the app does with a `tryVirtualPress`.
      if effects.contains(.tryVirtualPress), shieldCatches { engine.virtualPressPosted() }
      return effects
    }

    mutating func hold(_ keys: ModifierSet) -> [GestureEngine.Effect] {
      held = keys
      return feed(.keysChanged)
    }
  }

  // MARK: Without a press

  @Test func aClickFreeGestureNeedsNoShieldAndNoPress() {
    var session = Session(gestures: [Self.plainMove])
    #expect(session.hold([.fn, .control]) == [])
    #expect(session.feed(.pointerMoved) == [.begin(Self.plainMove, onSameWindow: false)])
    #expect(session.feed(.pointerMoved) == [.update])
    #expect(session.hold([]) == [.end, .flightOver])
    #expect(!session.engine.isShieldUp)
  }

  // MARK: Virtual press

  @Test func aVirtualPressIsPostedAtTheBeginAndReleasedAtTheEnd() {
    var session = Session(gestures: [Self.move])
    #expect(session.hold(Self.keys) == [])
    #expect(
      session.feed(.pointerMoved) == [
        .raiseShield, .tryVirtualPress, .begin(Self.move, onSameWindow: false),
      ])
    #expect(session.engine.press.virtual == .down)
    #expect(session.feed(.virtualPress) == [])
    // The system now reports a press — ours. The move just carries on.
    #expect(session.feed(.pointerMoved) == [.update])
    #expect(session.feed(.tick(pointerMoved: true)) == [.update])
    #expect(session.hold([]) == [.endVirtualPress(.release), .end, .flightOver, .lowerShield])
    #expect(session.engine.press.virtual == .none)
  }

  @Test func noWindowMeansNoVirtualPress() {
    // From a session log: the window under the pointer could not be reached,
    // and the press was posted anyway, a moment after the driver gave up.
    var session = Session(gestures: [Self.move])
    session.shieldCatches = false
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    #expect(session.engine.press.virtual == .pending)
    #expect(
      session.engine.foundNoWindow(run: session.engine.run) == [.endVirtualPress(.neverStarted)])
    // Movement goes on, and no longer asks for the press.
    session.shieldCatches = true
    #expect(session.feed(.pointerMoved) == [.update])
    #expect(session.engine.press.virtual == .none)
    #expect(session.hold([]) == [.end, .flightOver, .lowerShield])
  }

  @Test func aVirtualPressAlreadyPostedIsReleasedWhenThereIsNoWindow() {
    var session = Session(gestures: [Self.move])
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    #expect(session.engine.press.virtual == .down)
    #expect(session.engine.foundNoWindow(run: session.engine.run) == [.endVirtualPress(.release)])
    #expect(session.hold([]) == [.end, .flightOver, .lowerShield])
  }

  /// The keys came up before the driver said it found no window: the
  /// release is already posted, and must not be posted twice.
  @Test func noWindowAfterTheGestureEndedPostsNothing() {
    var session = Session(gestures: [Self.move])
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    #expect(session.hold([]) == [.endVirtualPress(.release), .end, .flightOver, .lowerShield])
    #expect(session.engine.foundNoWindow(run: session.engine.run) == [])
  }

  @Test func noWindowForAnEarlierGestureLeavesTheCurrentOneAlone() {
    // The driver answers from its own queue: by the time it says a gesture
    // found nothing, the keys may have moved on to another.
    var session = Session(gestures: [Self.move, Self.plainMove])
    _ = session.hold([.fn, .control])
    _ = session.feed(.pointerMoved)
    let earlier = session.engine.run
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    #expect(session.engine.foundNoWindow(run: earlier) == [])
    #expect(session.engine.press.virtual == .down)
  }

  @Test func noWindowForAnEarlierRunOfTheSameGestureLeavesTheCurrentOneAlone() {
    // The first run waits on an application that does not answer; the user
    // lets go, holds the keys again and moves, before the driver gives up.
    var session = Session(gestures: [Self.move])
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    let first = session.engine.run
    _ = session.hold([])
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    #expect(session.engine.active == Self.move)
    #expect(session.engine.foundNoWindow(run: first) == [])
    #expect(session.engine.press.virtual == .down)
    #expect(session.engine.foundNoWindow(run: session.engine.run) == [.endVirtualPress(.release)])
  }

  @Test func noWindowAfterAStopMatchesNothing() {
    var session = Session(gestures: [Self.move])
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    let before = session.engine.run
    _ = session.engine.stop()
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    #expect(session.engine.foundNoWindow(run: before) == [])
  }

  @Test func theVirtualPressWaitsForTheShield() {
    var session = Session(gestures: [Self.move])
    session.shieldCatches = false
    _ = session.hold(Self.keys)
    #expect(
      session.feed(.pointerMoved) == [
        .raiseShield, .tryVirtualPress, .begin(Self.move, onSameWindow: false),
      ])
    #expect(session.engine.press.virtual == .pending)
    // Asked for again on every tick, moving or not, until it is posted; not
    // on every event as well.
    #expect(session.feed(.pointerMoved) == [.update])
    #expect(session.feed(.tick(pointerMoved: false)) == [.tryVirtualPress])
    #expect(session.feed(.tick(pointerMoved: true)) == [.update, .tryVirtualPress])
    session.shieldCatches = true
    #expect(session.feed(.tick(pointerMoved: false)) == [.tryVirtualPress])
    #expect(session.engine.press.virtual == .down)
    #expect(session.feed(.tick(pointerMoved: false)) == [])
    #expect(session.feed(.pointerMoved) == [.update])
  }

  @Test func aVirtualPressThatWasNeverPostedIsNotReleased() {
    var session = Session(gestures: [Self.move])
    session.shieldCatches = false
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    #expect(session.hold([]) == [.endVirtualPress(.neverStarted), .end, .flightOver, .lowerShield])
  }

  // MARK: Press and hold

  @Test func theShieldIsUpWhileThePressGesturesKeysAreHeld() {
    var session = Session(gestures: [Self.resize])
    #expect(session.hold(Self.keys) == [.raiseShield])
    #expect(session.engine.selected == Self.resize)
    // Moving without pressing does nothing.
    #expect(session.feed(.pointerMoved) == [])
    #expect(session.hold([]) == [.lowerShield])
  }

  @Test func pressAndDragRunsThePressGesture() {
    var session = Session(gestures: [Self.resize])
    _ = session.hold(Self.keys)
    session.realPress = true
    #expect(session.feed(.press) == [])
    #expect(session.feed(.pointerDragged) == [.begin(Self.resize, onSameWindow: false)])
    #expect(session.feed(.pointerDragged) == [.update])
    session.realPress = false
    #expect(session.feed(.release) == [.end])
  }

  @Test func theShieldOutlastsTheKeysUntilTheRelease() {
    var session = Session(gestures: [Self.resize])
    _ = session.hold(Self.keys)
    session.realPress = true
    _ = session.feed(.press)
    _ = session.feed(.pointerDragged)
    // Keys up, still pressing: the gesture ends, the shield stays.
    #expect(session.hold([]) == [.end, .flightOver])
    #expect(session.engine.isShieldUp)
    session.realPress = false
    #expect(session.feed(.release) == [.lowerShield])
  }

  /// A row just added in the settings has no keys yet. Letting go of the
  /// keys before the press leaves no keys held, and that must not select it.
  @Test func aPressGestureWithNoKeysNeverRuns() {
    let unfinished = WindowGesture(operation: .move, modifiers: [], press: .held)
    var session = Session(gestures: [Self.resize, unfinished])
    _ = session.hold(Self.keys)
    session.realPress = true
    _ = session.feed(.press)
    #expect(session.feed(.pointerDragged) == [.begin(Self.resize, onSameWindow: false)])
    #expect(session.hold([]) == [.end, .flightOver])
    #expect(session.feed(.pointerDragged) == [])
    session.realPress = false
    #expect(session.feed(.release) == [.lowerShield])
    // No flight is left behind: the next gesture picks its own window.
    _ = session.hold(Self.keys)
    session.realPress = true
    _ = session.feed(.press)
    #expect(session.feed(.pointerDragged) == [.begin(Self.resize, onSameWindow: false)])
  }

  // MARK: A real press during a virtual one

  /// The session of 22:27:01–22:27:02: move, press mid-move, drag, release.
  @Test func aRealPressMidMoveHandsOverToTheResize() {
    var session = Session(gestures: [Self.move, Self.resize])
    #expect(session.hold(Self.keys) == [.raiseShield])
    #expect(
      session.feed(.pointerMoved) == [.tryVirtualPress, .begin(Self.move, onSameWindow: false)])
    _ = session.feed(.virtualPress)
    #expect(session.feed(.pointerMoved) == [.update])
    // The user presses. No press event arrives; the movement turns into drags.
    session.realPress = true
    #expect(
      session.feed(.pointerDragged) == [
        .endVirtualPress(.handedOver), .end, .begin(Self.resize, onSameWindow: true),
      ])
    #expect(session.feed(.pointerDragged) == [.update])
    session.realPress = false
    #expect(session.feed(.release) == [.end])
    // And the next movement moves again, with a new virtual press.
    #expect(
      session.feed(.pointerMoved) == [.tryVirtualPress, .begin(Self.move, onSameWindow: true)])
  }

  /// The bug of 22:27:06: after the release, the timer notices first and
  /// restarts the move; drags from the old press are still on their way.
  /// They must not be taken for a new press.
  @Test func dragsLeftOverFromTheOldPressAreNotANewPress() {
    var session = Session(gestures: [Self.move, Self.resize])
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    _ = session.feed(.virtualPress)
    session.realPress = true
    _ = session.feed(.pointerDragged)
    #expect(session.engine.active == Self.resize)

    // The finger comes up. The timer sees it before the release event does.
    session.realPress = false
    #expect(
      session.feed(.tick(pointerMoved: true)) == [
        .end, .tryVirtualPress, .begin(Self.move, onSameWindow: true),
      ])
    // Now the stragglers: the release, and drags sent before it.
    #expect(session.feed(.release) == [])
    #expect(session.feed(.pointerDragged) == [.update])
    #expect(session.engine.active == Self.move)
    // Our own press comes back; from here on a drag is a real press again.
    _ = session.feed(.virtualPress)
    #expect(session.feed(.pointerMoved) == [.update])
    // Released properly at the end: the system is not left with a press.
    #expect(session.hold([]) == [.endVirtualPress(.release), .end, .flightOver, .lowerShield])
  }

  @Test func aRealClickEndsAVirtualPressGestureThatHasNoPressSibling() {
    var session = Session(gestures: [Self.move])
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    _ = session.feed(.virtualPress)
    session.realPress = true
    // Nothing takes a press on these keys: the move ends, and the user's
    // press replaces ours rather than being cut short by a release.
    #expect(session.feed(.pointerDragged) == [.endVirtualPress(.handedOver), .end])
    // That press began on the shield, so the shield sees it out: the app
    // under the pointer must not get the end of a press it never saw begin.
    #expect(session.feed(.pointerDragged) == [])
    #expect(session.engine.isShieldUp)
    session.realPress = false
    #expect(session.feed(.release) == [.lowerShield])
    #expect(
      session.feed(.pointerMoved) == [
        .raiseShield, .tryVirtualPress, .begin(Self.move, onSameWindow: true),
      ])
  }

  // MARK: Flights

  @Test func moveThenResizeThenSymmetricResizeAndBack() {
    var session = Session(gestures: [Self.move, Self.resize, Self.symmetric])
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    _ = session.feed(.virtualPress)
    session.realPress = true
    #expect(
      session.feed(.pointerDragged) == [
        .endVirtualPress(.handedOver), .end, .begin(Self.resize, onSameWindow: true),
      ])
    // One more key, still pressing.
    #expect(session.hold(Self.more) == [.end])
    #expect(session.feed(.pointerDragged) == [.begin(Self.symmetric, onSameWindow: true)])
    // Back down: the key, then the press.
    #expect(session.hold(Self.keys) == [.end])
    #expect(session.feed(.pointerDragged) == [.begin(Self.resize, onSameWindow: true)])
    session.realPress = false
    #expect(session.feed(.release) == [.end])
    #expect(
      session.feed(.pointerMoved) == [.tryVirtualPress, .begin(Self.move, onSameWindow: true)])
    // The shield was up throughout.
    #expect(session.engine.isShieldUp)
    // The flight is over only now, once: what is set up for its window (the
    // application's enhanced user interface off) lasts from its first
    // gesture to its last. Restored in between, the application animated
    // AeroSpace putting the window back after one gesture, while the next
    // one began.
    #expect(session.hold([]) == [.endVirtualPress(.release), .end, .flightOver, .lowerShield])
  }

  // MARK: Native move

  @Test func aNativeMoveNeedsNoShield() {
    var session = Session(gestures: [Self.native])
    #expect(session.hold(Self.keys) == [])
    session.realPress = true
    #expect(session.feed(.press) == [])
    #expect(session.feed(.pointerDragged) == [.begin(Self.native, onSameWindow: false)])
    // The keys come up mid-drag; macOS keeps dragging.
    #expect(session.hold([]) == [.flightOver])
    #expect(session.feed(.pointerDragged) == [.update])
    session.realPress = false
    #expect(session.feed(.release) == [.end])
    #expect(!session.engine.isShieldUp)
  }

  /// A native move and a press-and-hold gesture on the same keys: the
  /// first in the list decides, for the shield as for the gesture.
  @Test func aNativeMoveListedFirstTakesThePressFromAResizeOnTheSameKeys() {
    var session = Session(gestures: [Self.native, Self.resize])
    #expect(session.hold(Self.keys) == [])
    session.realPress = true
    _ = session.feed(.press)
    #expect(session.feed(.pointerDragged).contains(.begin(Self.native, onSameWindow: false)))
    #expect(!session.engine.isShieldUp)
  }

  @Test func aResizeListedFirstTakesThePressFromANativeMoveOnTheSameKeys() {
    var session = Session(gestures: [Self.resize, Self.native])
    #expect(session.hold(Self.keys) == [.raiseShield])
    session.realPress = true
    _ = session.feed(.press)
    #expect(session.feed(.pointerDragged).contains(.begin(Self.resize, onSameWindow: false)))
    #expect(session.engine.isShieldUp)
  }

  // MARK: When the pointer matters

  @Test func thePointerMattersFromTheKeysToTheEnd() {
    var session = Session(gestures: [Self.plainMove])
    #expect(!session.engine.needsPointer)
    // On the way to the gesture's keys, and with keys of no gesture.
    _ = session.hold([.fn])
    #expect(!session.engine.needsPointer)
    _ = session.hold([.fn, .control])
    #expect(session.engine.needsPointer)
    _ = session.feed(.pointerMoved)
    #expect(session.engine.needsPointer)
    _ = session.hold([])
    #expect(!session.engine.needsPointer)
  }

  @Test func anOrdinaryDragNeedsNoPointer() {
    var session = Session(gestures: [Self.plainMove, Self.native])
    session.realPress = true
    _ = session.feed(.press)
    #expect(!session.engine.needsPointer)
  }

  /// A native move is decided at the press: letting the keys go before the
  /// first drag does not stop macOS, nor the gesture.
  @Test func aNativeMoveNeedsThePointerFromThePressWhateverTheKeysDo() {
    var session = Session(gestures: [Self.native])
    _ = session.hold(Self.keys)
    session.realPress = true
    _ = session.feed(.press)
    #expect(session.engine.needsPointer)
    _ = session.hold([])
    #expect(session.engine.needsPointer)
    #expect(session.feed(.pointerDragged) == [.begin(Self.native, onSameWindow: false)])
    session.realPress = false
    _ = session.feed(.release)
    #expect(!session.engine.needsPointer)
  }

  /// A press that took over from the virtual one is told apart by how the
  /// pointer's movement arrives.
  @Test func aPressSeenOutByTheShieldStillNeedsThePointer() {
    var session = Session(gestures: [Self.resize])
    _ = session.hold(Self.keys)
    session.realPress = true
    _ = session.feed(.press)
    _ = session.feed(.pointerDragged)
    _ = session.hold([])
    #expect(session.engine.isShieldUp)
    #expect(session.engine.needsPointer)
    session.realPress = false
    _ = session.feed(.release)
    #expect(!session.engine.needsPointer)
  }

  // MARK: Stopping

  @Test func stoppingLeavesNothingHeldOrUp() {
    var session = Session(gestures: [Self.move])
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    #expect(session.engine.stop() == [.endVirtualPress(.release), .end, .flightOver, .lowerShield])
    #expect(session.engine.active == nil)
    #expect(!session.engine.isShieldUp)
    #expect(session.engine.press.virtual == .none)
    #expect(session.engine.stop() == [])
  }

  @Test func disablingEndsTheGesture() {
    var session = Session(gestures: [Self.move])
    _ = session.hold(Self.keys)
    _ = session.feed(.pointerMoved)
    let effects = session.engine.handle(
      .pointerMoved, held: Self.keys, systemReportsPress: true, gestures: session.gestures,
      enabled: false)
    #expect(effects == [.endVirtualPress(.release), .end, .flightOver, .lowerShield])
  }
}
