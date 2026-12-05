import CoreGraphics
import Testing

@testable import PoltergeistCore

@Suite struct GestureDemoTests {
  let move = WindowGesture(operation: .move, modifiers: [.fn, .control])
  let resize = WindowGesture(operation: .resize, modifiers: [.fn, .control, .option])

  /// When the pointer has arrived, before anything is let go.
  let arrived = GestureDemo.arrive + 0.1

  @Test func nothingMovesUntilThePointerDoes() {
    let demo = GestureDemo(gesture: move)
    let before = demo.scene(at: GestureDemo.begin - 0.01)
    #expect(before.window == GestureDemo.window)
    #expect(before.keysHeld)
    let resting = demo.scene(at: 0.1)
    #expect(!resting.keysHeld)
  }

  /// What a switched-off gesture shows: nothing held, nothing lit, nothing
  /// moved, and fully there rather than fading.
  @Test func atRestNothingHappens() {
    var gesture = move
    gesture.press = .virtual
    gesture.commands = [GestureCommand(on: .begin, run: "true")]
    let rest = GestureDemo(gesture: gesture).scene(at: GestureDemo.restTime)
    #expect(!rest.keysHeld)
    #expect(!rest.isPressed)
    #expect(rest.commands.allSatisfy { $0.lit == 0 })
    #expect(rest.window == GestureDemo.window)
    #expect(rest.opacity == 1)
  }

  @Test func aMoveCarriesTheWindowWithThePointer() {
    let demo = GestureDemo(gesture: move)
    let start = demo.scene(at: 0.1)
    let end = demo.scene(at: arrived)
    let pointerMoved = CGVector(
      dx: (end.pointer?.x ?? 0) - (start.pointer?.x ?? 0),
      dy: (end.pointer?.y ?? 0) - (start.pointer?.y ?? 0))
    #expect(pointerMoved == GestureDemo.moveBy)
    #expect(end.window == GestureDemo.window.offsetBy(dx: pointerMoved.dx, dy: pointerMoved.dy))
    #expect(end.screen == nil)
    #expect(end.dragged == nil && end.anchor == nil)
  }

  @Test(arguments: ResizeMode.allCases)
  func aResizeIsPoltergeistsOwnGeometry(mode: ResizeMode) {
    var gesture = resize
    gesture.resizeMode = mode
    let demo = GestureDemo(gesture: gesture)
    let end = demo.scene(at: arrived)
    let expected = ResizeGeometry.frame(
      from: GestureDemo.window, dragging: .bottomRight,
      by: CGVector(dx: GestureDemo.resizeBy.width, dy: GestureDemo.resizeBy.height), mode: mode)
    #expect(end.window == expected)
    #expect(end.window.width > GestureDemo.window.width)
    #expect(end.dragged == CGPoint(x: expected.maxX, y: expected.maxY))
    #expect(
      end.anchor
        == ResizeGeometry.anchor(of: GestureDemo.window, corner: .bottomRight, mode: mode))
  }

  @Test func theBottomRightCornerIsNotTheNearest() {
    let demo = GestureDemo(gesture: resize)
    let scene = demo.scene(at: 0.1)
    let pointer = scene.pointer ?? .zero
    #expect(Corner.nearest(to: pointer, in: scene.window) == .bottomLeft)
    #expect(demo.corner == .bottomRight)
  }

  @Test func theNearestCornerIsTheOneThePointerStartsBy() {
    var gesture = resize
    gesture.resizeFromNearestCorner = true
    for corner in Corner.allCases {
      let demo = GestureDemo(gesture: gesture, nearestCorner: corner)
      let scene = demo.scene(at: 0.1)
      #expect(Corner.nearest(to: scene.pointer ?? .zero, in: scene.window) == corner)
      // It drags that corner outwards: the window grows.
      let end = demo.scene(at: arrived)
      #expect(end.window.width > GestureDemo.window.width)
      #expect(end.window.height > GestureDemo.window.height)
    }
    #expect(GestureDemo(gesture: gesture).corner == .bottomLeft)
  }

  @Test func theWindowComesToTheFrontOnlyWhenAsked() {
    var gesture = move
    gesture.bringsToFront = false
    #expect(!GestureDemo(gesture: gesture).scene(at: arrived).isInFront)
    gesture.bringsToFront = true
    let demo = GestureDemo(gesture: gesture)
    #expect(!demo.scene(at: GestureDemo.begin - 0.01).isInFront)
    #expect(demo.scene(at: GestureDemo.begin).isInFront)
  }

  @Test func aNativeMovesClickBringsItToTheFront() {
    let native = WindowGesture(operation: .nativeMove, modifiers: [])
    let demo = GestureDemo(gesture: native)
    #expect(!demo.scene(at: GestureDemo.pressDown - 0.01).isInFront)
    let pressed = demo.scene(at: GestureDemo.pressDown)
    #expect(pressed.isInFront)
    #expect(pressed.press == .real && pressed.isPressed)
    #expect(pressed.keys == WindowGesture.nativeDragKeys)
  }

  @Test func aHeldPressComesBeforeTheMovement() {
    var gesture = move
    gesture.press = .held
    let demo = GestureDemo(gesture: gesture)
    let pressed = demo.scene(at: GestureDemo.pressDown)
    #expect(pressed.press == .real && pressed.isPressed)
    #expect(pressed.window == GestureDemo.window)
    #expect(!demo.scene(at: GestureDemo.pressUp).isPressed)
  }

  @Test func aVirtualPressIsHeldFromTheBeginToTheKeysRelease() {
    var gesture = move
    gesture.press = .virtual
    let demo = GestureDemo(gesture: gesture)
    #expect(demo.scene(at: GestureDemo.begin - 0.01).isPressed == false)
    #expect(demo.scene(at: GestureDemo.begin).isPressed)
    #expect(demo.scene(at: GestureDemo.keysUp - 0.01).isPressed)
    #expect(demo.scene(at: GestureDemo.keysUp).isPressed == false)
    #expect(demo.scene(at: GestureDemo.begin).press == .virtual)
  }

  @Test func noCommandsNoneShown() {
    var gesture = move
    gesture.commands = [GestureCommand(on: .begin, run: "")]  // being typed: never run
    #expect(GestureDemo(gesture: gesture).scene(at: arrived).commands.isEmpty)
  }

  @Test func beginCommandsLightUpAsThePointerStartsMoving() {
    var gesture = move
    gesture.commands = [GestureCommand(on: .begin, run: "say hi")]
    let demo = GestureDemo(gesture: gesture)
    #expect(demo.scene(at: GestureDemo.begin - 0.01).commands == [.init(.begin, lit: 0)])
    #expect(demo.scene(at: GestureDemo.begin).commands == [.init(.begin, lit: 1)])
    let fading = demo.scene(at: GestureDemo.begin + GestureDemo.commandHold + 0.2).commands
    #expect(fading.first.map { $0.lit > 0 && $0.lit < 1 } == true)
    #expect(demo.scene(at: arrived).commands == [.init(.begin, lit: 0)])
  }

  @Test(arguments: [Press.none, .virtual, .held])
  func endCommandsLightUpWhenTheGestureEnds(press: Press) {
    var gesture = move
    gesture.press = press
    gesture.commands = [
      GestureCommand(on: .end, run: "b"), GestureCommand(on: .begin, run: "a"),
    ]
    let demo = GestureDemo(gesture: gesture)
    // A held press ends the gesture at its release; otherwise the keys do.
    let end = press == .held ? GestureDemo.pressUp : GestureDemo.keysUp
    #expect(demo.scene(at: end - 0.01).commands.map(\.phase) == [.begin, .end])
    #expect(demo.scene(at: end - 0.01).commands.last?.lit == 0)
    #expect(demo.scene(at: end).commands.last?.lit == 1)
  }

  @Test func noPressNoPress() {
    let scene = GestureDemo(gesture: move).scene(at: arrived)
    #expect(scene.press == .none && !scene.isPressed)
  }

  /// The demo fades out and in where it begins, so it loops without a seam.
  @Test func itLoopsWithoutASeam() {
    let demo = GestureDemo(gesture: resize)
    #expect(demo.scene(at: 0).opacity == 0)
    #expect(demo.scene(at: GestureDemo.duration - 0.0001).opacity < 0.01)
    #expect(demo.scene(at: GestureDemo.stillTime).opacity == 1)
    var first = demo.scene(at: 1.5)
    var later = demo.scene(at: 1.5 + 3 * GestureDemo.duration)
    #expect(abs(first.window.width - later.window.width) < 0.001)
    #expect(abs((first.pointer?.x ?? 0) - (later.pointer?.x ?? 0)) < 0.001)
    first.window = later.window
    first.pointer = later.pointer
    first.dragged = later.dragged
    later.opacity = first.opacity
    #expect(first == later)
  }

  @Test func theStillShowsTheGestureHeldAtItsEnd() {
    var gesture = resize
    gesture.press = .held
    let still = GestureDemo(gesture: gesture).scene(at: GestureDemo.stillTime)
    #expect(still.keysHeld && still.isPressed)
    #expect(still == GestureDemo(gesture: gesture).scene(at: arrived))
  }

  @Test(arguments: [false, true])
  func everythingStaysInTheScene(nearest: Bool) {
    for operation in WindowGesture.Operation.allCases {
      for mode in ResizeMode.allCases {
        var gesture = WindowGesture(operation: operation, modifiers: [.control])
        gesture.resizeMode = mode
        gesture.resizeFromNearestCorner = nearest
        for corner in Corner.allCases {
          let demo = GestureDemo(gesture: gesture, nearestCorner: corner)
          for step in 0...46 {
            let scene = demo.scene(at: Double(step) / 10)
            let bounds = CGRect(origin: .zero, size: GestureScene.size)
            #expect(bounds.contains(scene.window), "\(gesture.label) \(corner) at \(step)")
          }
        }
      }
    }
  }
}

@Suite struct LiveSceneTests {
  /// Within rounding: the scene is scaled.
  func close(_ point: CGPoint?, _ expected: CGPoint) -> Bool {
    guard let point else { return false }
    return abs(point.x - expected.x) < 0.001 && abs(point.y - expected.y) < 0.001
  }

  let resize = WindowGesture(operation: .resize, modifiers: [.fn])

  let screen = CGRect(x: 0, y: 0, width: 1728, height: 1117)

  /// The window on its screen, at the screen's scale, which a move does not
  /// change: the window keeps its size in the picture however far it goes.
  @Test func theWindowIsDrawnOnItsScreenAtOneScale() {
    let start = CGRect(x: 200, y: 120, width: 900, height: 640)
    let move = WindowGesture(operation: .move, modifiers: [.fn])
    let near = GestureScene.live(
      gesture: move, corner: nil, start: start, frame: start,
      pointer: CGPoint(x: 300, y: 200), screen: screen)
    let far = GestureScene.live(
      gesture: move, corner: nil, start: start, frame: start.offsetBy(dx: 500, dy: 300),
      pointer: CGPoint(x: 1000, y: 600), screen: screen)
    let bounds = CGRect(origin: .zero, size: GestureScene.size)
    #expect(bounds.contains(near.screen ?? .null))
    #expect(near.screen == far.screen)
    #expect(abs(near.window.width - far.window.width) < 0.001)
    let scale = (near.screen?.width ?? 0) / screen.width
    #expect(abs(near.window.width - start.width * scale) < 0.001)
    #expect(far.window.minX > near.window.minX)
  }

  /// Only a window taken off its screen makes the picture take in more.
  @Test func aWindowOffItsScreenIsStillInThePicture() {
    let start = CGRect(x: 1400, y: 120, width: 900, height: 640)
    let scene = GestureScene.live(
      gesture: WindowGesture(operation: .move, modifiers: [.fn]), corner: nil, start: start,
      frame: start, pointer: CGPoint(x: 1500, y: 200), screen: screen)
    let bounds = CGRect(origin: .zero, size: GestureScene.size)
    #expect(bounds.insetBy(dx: -0.001, dy: -0.001).contains(scene.window))
  }

  @Test func aResizeMarksTheCornerThatFollowsAndThePointThatStays() {
    let start = CGRect(x: 200, y: 120, width: 900, height: 640)
    let frame = CGRect(x: 200, y: 120, width: 1400, height: 700)
    let scene = GestureScene.live(
      gesture: resize, corner: .bottomRight, start: start, frame: frame,
      pointer: CGPoint(x: 1590, y: 810), screen: screen)
    #expect(close(scene.dragged, CGPoint(x: scene.window.maxX, y: scene.window.maxY)))
    #expect(close(scene.anchor, scene.window.origin))
    #expect(scene.keysHeld && scene.keys == [.fn])
  }

  @Test func withoutAScreenTheWindowStillFits() {
    let start = CGRect(x: 0, y: 0, width: 300, height: 200)
    let scene = GestureScene.live(
      gesture: WindowGesture(operation: .move, modifiers: [.fn]), corner: nil, start: start,
      frame: start, pointer: CGPoint(x: 10, y: 10), screen: nil)
    #expect(scene.screen == nil)
    #expect(scene.dragged == nil)
    #expect(CGRect(origin: .zero, size: GestureScene.size).contains(scene.window))
  }

  @Test func pressKinds() {
    var gesture = WindowGesture(operation: .move, modifiers: [.fn])
    #expect(GestureScene.pressKind(of: gesture) == .none)
    gesture.press = .virtual
    #expect(GestureScene.pressKind(of: gesture) == .virtual)
    gesture.press = .held
    #expect(GestureScene.pressKind(of: gesture) == .real)
    #expect(
      GestureScene.pressKind(of: WindowGesture(operation: .nativeMove, modifiers: [])) == .real)
  }
}
