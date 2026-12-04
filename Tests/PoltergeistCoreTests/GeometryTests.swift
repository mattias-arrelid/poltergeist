import CoreGraphics
import Testing

@testable import PoltergeistCore

@Suite struct CornerTests {
  let frame = CGRect(x: 100, y: 200, width: 400, height: 300)

  @Test(arguments: [
    (CGPoint(x: 110, y: 210), Corner.topLeft),
    (CGPoint(x: 490, y: 210), Corner.topRight),
    (CGPoint(x: 110, y: 490), Corner.bottomLeft),
    (CGPoint(x: 490, y: 490), Corner.bottomRight),
    // The exact centre goes to bottom-right, the conventional resize corner.
    (CGPoint(x: 300, y: 350), Corner.bottomRight),
  ])
  func nearest(point: CGPoint, expected: Corner) {
    #expect(Corner.nearest(to: point, in: frame) == expected)
  }
}

@Suite struct ResizeGeometryTests {
  let start = CGRect(x: 100, y: 200, width: 400, height: 300)
  let drag = CGVector(dx: 30, dy: -20)

  @Test func bottomRightKeepsOrigin() {
    let frame = ResizeGeometry.frame(from: start, dragging: .bottomRight, by: drag)
    #expect(frame == CGRect(x: 100, y: 200, width: 430, height: 280))
  }

  @Test func topLeftKeepsBottomRightCorner() {
    let frame = ResizeGeometry.frame(from: start, dragging: .topLeft, by: drag)
    #expect(frame == CGRect(x: 130, y: 180, width: 370, height: 320))
    #expect(frame.maxX == start.maxX)
    #expect(frame.maxY == start.maxY)
  }

  @Test func topRightKeepsBottomLeftCorner() {
    let frame = ResizeGeometry.frame(from: start, dragging: .topRight, by: drag)
    #expect(frame == CGRect(x: 100, y: 180, width: 430, height: 320))
  }

  @Test func bottomLeftKeepsTopRightCorner() {
    let frame = ResizeGeometry.frame(from: start, dragging: .bottomLeft, by: drag)
    #expect(frame == CGRect(x: 130, y: 200, width: 370, height: 280))
  }

  @Test(arguments: Corner.allCases)
  func zeroTranslationIsIdentity(corner: Corner) {
    #expect(ResizeGeometry.frame(from: start, dragging: corner, by: .zero) == start)
  }

  @Test(arguments: Corner.allCases)
  func clampsToMinimumWithoutMovingTheAnchor(corner: Corner) {
    // Drag every corner far past the opposite one.
    let huge = CGVector(
      dx: corner == .topLeft || corner == .bottomLeft ? 5000 : -5000,
      dy: corner == .topLeft || corner == .topRight ? 5000 : -5000
    )
    let frame = ResizeGeometry.frame(from: start, dragging: corner, by: huge)
    #expect(frame.size == ResizeGeometry.minimumSize)
    // The corner opposite the dragged one must not have moved.
    switch corner {
    case .topLeft:
      #expect(frame.maxX == start.maxX && frame.maxY == start.maxY)
    case .topRight:
      #expect(frame.minX == start.minX && frame.maxY == start.maxY)
    case .bottomLeft:
      #expect(frame.maxX == start.maxX && frame.minY == start.minY)
    case .bottomRight:
      #expect(frame.minX == start.minX && frame.minY == start.minY)
    }
  }

  @Test func returningToStartRestoresFrameAfterClamping() {
    // Total-translation based: overshooting the minimum and coming back does not drift.
    _ = ResizeGeometry.frame(from: start, dragging: .topLeft, by: CGVector(dx: 5000, dy: 5000))
    #expect(ResizeGeometry.frame(from: start, dragging: .topLeft, by: .zero) == start)
  }

  @Test func reanchorsWhenApplicationRefusesSize() {
    // We asked for 370x320 from the top-left, the app only went down to 380x320.
    let actual = ResizeGeometry.anchoredFrame(
      start: start, corner: .topLeft, size: CGSize(width: 380, height: 320))
    #expect(actual == CGRect(x: 120, y: 180, width: 380, height: 320))
    #expect(actual.maxX == start.maxX)
  }

  @Test func movingKeepsSize() {
    let frame = ResizeGeometry.frame(from: start, movedBy: drag)
    #expect(frame == CGRect(x: 130, y: 180, width: 400, height: 300))
  }

  @Test func convertsAppKitToAccessibilityCoordinates() {
    let point = ResizeGeometry.accessibilityPoint(
      fromAppKit: CGPoint(x: 10, y: 100), primaryScreenHeight: 1000)
    #expect(point == CGPoint(x: 10, y: 900))
  }
}

@Suite struct ResizeModeGeometryTests {
  let start = CGRect(x: 100, y: 200, width: 400, height: 300)

  @Test func symmetricGrowsEquallyOnBothSides() {
    let frame = ResizeGeometry.frame(
      from: start, dragging: .bottomRight, by: CGVector(dx: 30, dy: 10), mode: .symmetric)
    #expect(frame == CGRect(x: 70, y: 190, width: 460, height: 320))
  }

  @Test(arguments: Corner.allCases)
  func symmetricKeepsTheCentre(corner: Corner) {
    let frame = ResizeGeometry.frame(
      from: start, dragging: corner, by: CGVector(dx: -37, dy: 52), mode: .symmetric)
    #expect(frame.midX == start.midX)
    #expect(frame.midY == start.midY)
  }

  @Test func symmetricFromTopLeftMirrorsTheDirection() {
    // Dragging the top-left corner up and left grows the window.
    let frame = ResizeGeometry.frame(
      from: start, dragging: .topLeft, by: CGVector(dx: -30, dy: -10), mode: .symmetric)
    #expect(frame == CGRect(x: 70, y: 190, width: 460, height: 320))
  }

  @Test func symmetricClampsAroundTheCentre() {
    let frame = ResizeGeometry.frame(
      from: start, dragging: .bottomRight, by: CGVector(dx: -5000, dy: -5000), mode: .symmetric)
    #expect(frame.size == ResizeGeometry.minimumSize)
    #expect(frame.midX == start.midX && frame.midY == start.midY)
  }

  @Test(arguments: Corner.allCases)
  func aspectRatioIsPreserved(corner: Corner) {
    for translation in [
      CGVector(dx: 80, dy: 5), CGVector(dx: -40, dy: 90), CGVector(dx: -120, dy: -60),
    ] {
      let frame = ResizeGeometry.frame(
        from: start, dragging: corner, by: translation, mode: .aspectRatio)
      #expect(abs(frame.width / frame.height - start.width / start.height) < 0.0001)
    }
  }

  // `start` is 400×300, so its diagonal is 500 long, in direction (0.8, 0.6).

  @Test func aspectRatioDragAlongTheDiagonalMovesTheCornerWithThePointer() {
    let frame = ResizeGeometry.frame(
      from: start, dragging: .bottomRight, by: CGVector(dx: 80, dy: 60), mode: .aspectRatio)
    #expect(frame == CGRect(x: 100, y: 200, width: 480, height: 360))
  }

  @Test func aspectRatioUsesTheDragsComponentAlongTheDiagonal() {
    // (100, 0) has a component of 80 along the diagonal: the diagonal grows
    // from 500 to 580, a factor of 1.16.
    let frame = ResizeGeometry.frame(
      from: start, dragging: .bottomRight, by: CGVector(dx: 100, dy: 0), mode: .aspectRatio)
    #expect(abs(frame.width - 464) < 0.0001)
    #expect(abs(frame.height - 348) < 0.0001)
  }

  @Test func aspectRatioShrinksOnASingleAxisDrag() {
    // Dragging straight left must shrink the window, not be ignored.
    let frame = ResizeGeometry.frame(
      from: start, dragging: .bottomRight, by: CGVector(dx: -100, dy: 0), mode: .aspectRatio)
    #expect(abs(frame.width - 336) < 0.0001)
    #expect(abs(frame.height - 252) < 0.0001)
    let up = ResizeGeometry.frame(
      from: start, dragging: .bottomRight, by: CGVector(dx: 0, dy: -100), mode: .aspectRatio)
    #expect(up.width < start.width && up.height < start.height)
  }

  @Test func aspectRatioIgnoresMovementAcrossTheDiagonal() {
    // (60, -80) is perpendicular to the diagonal (0.8, 0.6).
    let frame = ResizeGeometry.frame(
      from: start, dragging: .bottomRight, by: CGVector(dx: 60, dy: -80), mode: .aspectRatio)
    #expect(abs(frame.width - 400) < 0.0001 && abs(frame.height - 300) < 0.0001)
  }

  @Test(arguments: Corner.allCases)
  func aspectRatioIsSymmetricAcrossCorners(corner: Corner) {
    // Dragging any corner outwards by the same amount gives the same size.
    let outwards = CGVector(dx: corner.isLeft ? -80 : 80, dy: corner.isTop ? -60 : 60)
    let frame = ResizeGeometry.frame(
      from: start, dragging: corner, by: outwards, mode: .aspectRatio)
    #expect(abs(frame.width - 480) < 0.0001 && abs(frame.height - 360) < 0.0001)
  }

  @Test func aspectRatioKeepsTheOppositeCorner() {
    let frame = ResizeGeometry.frame(
      from: start, dragging: .topLeft, by: CGVector(dx: -80, dy: -60), mode: .aspectRatio)
    #expect(frame.maxX == start.maxX && frame.maxY == start.maxY)
    #expect(frame.size == CGSize(width: 480, height: 360))
  }

  @Test func aspectRatioClampsWithoutDistorting() {
    let frame = ResizeGeometry.frame(
      from: start, dragging: .bottomRight, by: CGVector(dx: -5000, dy: -5000), mode: .aspectRatio)
    // Height reaches the 40pt minimum first; width keeps the 4:3 ratio.
    #expect(abs(frame.height - 40) < 0.0001)
    #expect(abs(frame.width / frame.height - 4.0 / 3.0) < 0.0001)
  }

  @Test func reanchoringASymmetricResizeRecentres() {
    let actual = ResizeGeometry.anchoredFrame(
      start: start, corner: .bottomRight, size: CGSize(width: 200, height: 100), mode: .symmetric)
    #expect(actual == CGRect(x: 200, y: 300, width: 200, height: 100))
  }

  @Test func anchorPoints() {
    #expect(
      ResizeGeometry.anchor(of: start, corner: .bottomRight, mode: .free) == CGPoint(x: 100, y: 200)
    )
    #expect(
      ResizeGeometry.anchor(of: start, corner: .topLeft, mode: .aspectRatio)
        == CGPoint(x: 500, y: 500))
    #expect(
      ResizeGeometry.anchor(of: start, corner: .topLeft, mode: .symmetric)
        == CGPoint(x: 300, y: 350))
  }

  @Test func aSizeWithinHalfAPointWasTaken() {
    let asked = CGSize(width: 800, height: 600)
    #expect(ResizeGeometry.took(CGSize(width: 800.4, height: 599.6), asked: asked))
    #expect(!ResizeGeometry.took(CGSize(width: 801, height: 600), asked: asked))
    #expect(!ResizeGeometry.took(CGSize(width: 800, height: 590), asked: asked))
  }
}
