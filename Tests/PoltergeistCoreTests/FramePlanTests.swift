import CoreGraphics
import Testing

@testable import PoltergeistCore

@Suite struct FramePlanTests {
  private let start = CGRect(x: 100, y: 200, width: 400, height: 300)
  /// Near the top-left corner.
  private let nearTopLeft = CGPoint(x: 110, y: 210)

  private func plan(
    _ operation: WindowGesture.Operation, nearest: Bool = false, mode: ResizeMode = .free
  ) -> FramePlan? {
    FramePlan(
      gesture: WindowGesture(
        operation: operation, modifiers: [.fn], resizeFromNearestCorner: nearest,
        resizeMode: mode),
      startFrame: start, startPointer: nearTopLeft)
  }

  @Test func aNativeMoveHasNoPlan() {
    #expect(plan(.nativeMove) == nil)
  }

  @Test func aMoveSetsOnlyThePosition() throws {
    let plan = try #require(plan(.move))
    let step = try #require(plan.step(to: CGPoint(x: 140, y: 190), after: start))
    #expect(step.target == CGRect(x: 130, y: 180, width: 400, height: 300))
    #expect(step.setsPosition && !step.setsSize && !step.readsBackSize)
  }

  @Test func aMoveToWhereItAlreadyIsAsksNothing() throws {
    let plan = try #require(plan(.move))
    let step = try #require(plan.step(to: CGPoint(x: 140, y: 190), after: start))
    #expect(plan.step(to: CGPoint(x: 140, y: 190), after: step.target) == nil)
  }

  @Test(arguments: [false, true])
  func aResizeToWhereItAlreadyIsAsksNothing(nearest: Bool) throws {
    let plan = try #require(plan(.resize, nearest: nearest))
    let step = try #require(plan.step(to: CGPoint(x: 140, y: 240), after: start))
    #expect(plan.step(to: CGPoint(x: 140, y: 240), after: step.target) == nil)
    // Dragged past the smallest size, towards the opposite corner: further
    // on, the window stays as it is.
    let inwards: CGFloat = nearest ? 1 : -1
    let smallest = try #require(
      plan.step(to: CGPoint(x: 1000 * inwards, y: 1000 * inwards), after: start))
    #expect(smallest.target.size == ResizeGeometry.minimumSize)
    #expect(
      plan.step(to: CGPoint(x: 2000 * inwards, y: 2000 * inwards), after: smallest.target) == nil)
  }

  @Test func theCornerIsBottomRightUnlessTheNearestIsAskedFor() throws {
    #expect(try #require(plan(.resize)).corner == .bottomRight)
    #expect(try #require(plan(.resize, nearest: true)).corner == .topLeft)
    #expect(try #require(plan(.move, nearest: true)).corner == .bottomRight)
  }

  /// From the bottom-right corner the origin stays put, so only the size is
  /// set; a refused size then moves nothing that should stay.
  @Test(arguments: [ResizeMode.free, .aspectRatio])
  func fromBottomRightOnlyTheSizeIsSet(mode: ResizeMode) throws {
    let plan = try #require(plan(.resize, mode: mode))
    let step = try #require(plan.step(to: CGPoint(x: 140, y: 240), after: start))
    #expect(!step.setsPosition && step.setsSize && !step.readsBackSize)
  }

  @Test func symmetricFromBottomRightSetsBothAndPinsTheCentre() throws {
    let plan = try #require(plan(.resize, mode: .symmetric))
    let step = try #require(plan.step(to: CGPoint(x: 140, y: 240), after: start))
    #expect(step.setsPosition && step.setsSize && step.readsBackSize)
  }

  @Test func fromAnotherCornerBothAreSetAndTheSizeReadBack() throws {
    let plan = try #require(plan(.resize, nearest: true))
    let step = try #require(plan.step(to: CGPoint(x: 140, y: 240), after: start))
    #expect(step.target == CGRect(x: 130, y: 230, width: 370, height: 270))
    #expect(step.setsPosition && step.setsSize && step.readsBackSize)
  }

  @Test func aRefusedSizeKeepsTheOppositeCornerWhereItWas() throws {
    let plan = try #require(plan(.resize, nearest: true))
    let step = try #require(plan.step(to: CGPoint(x: 140, y: 240), after: start))
    // The application kept a minimum width of 380.
    let origin = try #require(
      plan.correctedOrigin(for: CGSize(width: 380, height: 270), asked: step.target))
    // The bottom-right corner stays at (500, 500).
    #expect(origin == CGPoint(x: 120, y: 230))
  }

  @Test func aSizeTakenAsAskedNeedsNoCorrection() throws {
    let plan = try #require(plan(.resize, nearest: true))
    let step = try #require(plan.step(to: CGPoint(x: 140, y: 240), after: start))
    #expect(plan.correctedOrigin(for: step.target.size, asked: step.target) == nil)
  }
}

@Suite struct ObstacleTests {
  private func obstacle(
    _ operation: WindowGesture.Operation, fullScreen: Bool = false, canMove: Bool = true,
    canResize: Bool = true, systemDrag: Bool = true
  ) -> WindowGesture.Obstacle? {
    WindowGesture(operation: operation, modifiers: [.fn]).obstacle(
      isFullScreen: fullScreen, canMove: canMove, canResize: canResize,
      systemDragIsOn: systemDrag)
  }

  @Test func aWindowThatAllowsItHasNone() {
    #expect(obstacle(.move) == nil)
    #expect(obstacle(.resize) == nil)
    #expect(obstacle(.nativeMove) == nil)
  }

  @Test func fullScreenComesFirst() {
    #expect(obstacle(.move, fullScreen: true, canMove: false) == .fullScreen)
    #expect(obstacle(.nativeMove, fullScreen: true) == .fullScreen)
  }

  @Test func eachOperationNeedsItsOwnAbility() {
    #expect(obstacle(.move, canMove: false) == .cannotMove)
    #expect(obstacle(.move, canResize: false) == nil)
    #expect(obstacle(.resize, canResize: false) == .cannotResize)
    #expect(obstacle(.resize, canMove: false) == nil)
    #expect(obstacle(.nativeMove, canMove: false, systemDrag: false) == .systemDragOff)
  }
}
