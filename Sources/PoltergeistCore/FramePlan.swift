import CoreGraphics

/// What a move or resize asks of its window as the pointer moves: decided
/// here, carried out by the window driver, which only makes the calls.
public struct FramePlan: Equatable, Sendable {
  /// One update: the frame wanted, and the calls that get it.
  public struct Step: Equatable, Sendable {
    public var target: CGRect
    public var setsPosition: Bool
    public var setsSize: Bool
    /// Whether to read the size the application took, and pin the corner
    /// that stays put with `correctedOrigin(for:)`.
    public var readsBackSize: Bool
  }

  public let operation: WindowGesture.Operation
  public let startFrame: CGRect
  public let startPointer: CGPoint
  /// The corner that follows the pointer (resize only).
  public let corner: Corner
  public let mode: ResizeMode

  /// Nil for a native move: macOS moves the window, nobody sets its frame.
  public init?(gesture: WindowGesture, startFrame: CGRect, startPointer: CGPoint) {
    guard gesture.operation != .nativeMove else { return nil }
    operation = gesture.operation
    self.startFrame = startFrame
    self.startPointer = startPointer
    mode = gesture.resizeMode
    corner =
      gesture.operation == .resize && gesture.resizeFromNearestCorner
      ? .nearest(to: startPointer, in: startFrame)
      : .bottomRight
  }

  /// The update for `pointer`, or nil if it would ask for what `last`
  /// already asked.
  public func step(to pointer: CGPoint, after last: CGRect) -> Step? {
    let translation = CGVector(dx: pointer.x - startPointer.x, dy: pointer.y - startPointer.y)
    if operation == .move {
      let target = ResizeGeometry.frame(from: startFrame, movedBy: translation)
      guard target.origin != last.origin else { return nil }
      return Step(target: target, setsPosition: true, setsSize: false, readsBackSize: false)
    }
    let target = ResizeGeometry.frame(
      from: startFrame, dragging: corner, by: translation, mode: mode)
    guard target != last else { return nil }
    // From the bottom-right corner, freely or keeping the aspect ratio, the
    // origin is the fixed point: only the size changes, and a size the
    // application refuses moves nothing that should stay put.
    if corner == .bottomRight && mode != .symmetric {
      return Step(target: target, setsPosition: false, setsSize: true, readsBackSize: false)
    }
    return Step(target: target, setsPosition: true, setsSize: true, readsBackSize: true)
  }

  /// Where the window has to go to keep its fixed point, given the size the
  /// application actually took (a minimum size, size increments). Nil if it
  /// took the size asked for.
  public func correctedOrigin(for actual: CGSize, asked target: CGRect) -> CGPoint? {
    guard !ResizeGeometry.took(actual, asked: target.size) else { return nil }
    return ResizeGeometry.anchoredFrame(start: startFrame, corner: corner, size: actual, mode: mode)
      .origin
  }
}

extension WindowGesture {
  /// Why the gesture cannot run on a window, if it cannot.
  public enum Obstacle: Equatable, Sendable {
    case fullScreen
    case cannotMove
    case cannotResize
    /// A native move needs macOS's own setting, without which the drag is an
    /// ordinary one.
    case systemDragOff
  }

  /// Why this gesture cannot run on a window that says these things of
  /// itself, or nil if it can.
  ///
  /// - Parameter systemDragIsOn: read only for a native move.
  public func obstacle(
    isFullScreen: Bool, canMove: Bool, canResize: Bool, systemDragIsOn: @autoclosure () -> Bool
  ) -> Obstacle? {
    if isFullScreen { return .fullScreen }
    switch operation {
    case .move: return canMove ? nil : .cannotMove
    case .resize: return canResize ? nil : .cannotResize
    case .nativeMove: return systemDragIsOn() ? nil : .systemDragOff
    }
  }
}
