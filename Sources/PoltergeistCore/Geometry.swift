import CoreGraphics

/// The window corner that follows the pointer while resizing.
///
/// All geometry in this module uses the Accessibility coordinate space:
/// origin at the top-left of the primary display, y growing downwards.
public enum Corner: String, Sendable, CaseIterable {
  case topLeft, topRight, bottomLeft, bottomRight

  /// The corner of `frame` closest to `point`.
  public static func nearest(to point: CGPoint, in frame: CGRect) -> Corner {
    let left = point.x < frame.midX
    let top = point.y < frame.midY
    switch (left, top) {
    case (true, true): return .topLeft
    case (false, true): return .topRight
    case (true, false): return .bottomLeft
    case (false, false): return .bottomRight
    }
  }

  public var isLeft: Bool { self == .topLeft || self == .bottomLeft }
  public var isTop: Bool { self == .topLeft || self == .topRight }
}

public enum ResizeGeometry {
  /// Whether an application took the size it was asked for. Within half a
  /// point: applications round the frames they take.
  public static func took(_ size: CGSize, asked target: CGSize) -> Bool {
    abs(size.width - target.width) <= sizeTolerance
      && abs(size.height - target.height) <= sizeTolerance
  }

  static let sizeTolerance: CGFloat = 0.5

  /// Lower bound we apply ourselves; applications enforce their own (larger) minimum.
  public static let minimumSize = CGSize(width: 40, height: 40)

  /// The frame that results from dragging `corner` of `start` by `translation`.
  ///
  /// `translation` is the total pointer movement since the gesture began (not a
  /// per-event delta), so the result never drifts.
  public static func frame(
    from start: CGRect,
    dragging corner: Corner,
    by translation: CGVector,
    mode: ResizeMode = .free,
    minimumSize: CGSize = ResizeGeometry.minimumSize
  ) -> CGRect {
    // How far the dragged corner moved *outwards* on each axis.
    let outwards = CGSize(
      width: corner.isLeft ? -translation.dx : translation.dx,
      height: corner.isTop ? -translation.dy : translation.dy
    )
    let size: CGSize
    switch mode {
    case .free:
      size = CGSize(
        width: max(minimumSize.width, start.width + outwards.width),
        height: max(minimumSize.height, start.height + outwards.height)
      )
    case .symmetric:
      // The opposite corner mirrors the dragged one, so the size changes twice as fast.
      size = CGSize(
        width: max(minimumSize.width, start.width + 2 * outwards.width),
        height: max(minimumSize.height, start.height + 2 * outwards.height)
      )
    case .aspectRatio:
      guard start.width > 0, start.height > 0 else { return start }
      // Use the drag as one vector and take its component along the window's
      // diagonal: the dragged corner slides along that diagonal to the point
      // nearest the pointer. Every direction then does something sensible —
      // right or down grows, left or up shrinks, and moving across the
      // diagonal changes nothing. (Taking the larger of the two per-axis
      // factors instead would ignore a purely horizontal or vertical shrink.)
      let diagonalSquared = start.width * start.width + start.height * start.height
      let along = outwards.width * start.width + outwards.height * start.height
      let requested = 1 + along / diagonalSquared
      let smallest = max(minimumSize.width / start.width, minimumSize.height / start.height)
      let scale = max(requested, smallest)
      size = CGSize(width: start.width * scale, height: start.height * scale)
    }
    return anchoredFrame(start: start, corner: corner, size: size, mode: mode)
  }

  /// `start` moved by `translation` (total pointer movement since the gesture began).
  public static func frame(from start: CGRect, movedBy translation: CGVector) -> CGRect {
    start.offsetBy(dx: translation.dx, dy: translation.dy)
  }

  /// The point of `start` that a resize must not move: the centre for
  /// symmetric resizing, otherwise the corner opposite the dragged one.
  public static func anchor(of start: CGRect, corner: Corner, mode: ResizeMode) -> CGPoint {
    if mode == .symmetric { return CGPoint(x: start.midX, y: start.midY) }
    return CGPoint(
      x: corner.isLeft ? start.maxX : start.minX,
      y: corner.isTop ? start.maxY : start.minY
    )
  }

  /// The frame of the given `size` that keeps the anchor of `start` in place.
  ///
  /// Used both for the requested frame and to re-anchor after an application
  /// refused the requested size (minimum size, size increments, ...).
  public static func anchoredFrame(
    start: CGRect, corner: Corner, size: CGSize, mode: ResizeMode = .free
  ) -> CGRect {
    let anchor = anchor(of: start, corner: corner, mode: mode)
    if mode == .symmetric {
      return CGRect(
        x: anchor.x - size.width / 2, y: anchor.y - size.height / 2,
        width: size.width, height: size.height)
    }
    return CGRect(
      x: corner.isLeft ? anchor.x - size.width : anchor.x,
      y: corner.isTop ? anchor.y - size.height : anchor.y,
      width: size.width,
      height: size.height
    )
  }

  /// Converts a point from AppKit screen coordinates (origin bottom-left of the
  /// primary display, y up) to Accessibility coordinates (origin top-left, y down).
  public static func accessibilityPoint(fromAppKit point: CGPoint, primaryScreenHeight: CGFloat)
    -> CGPoint
  {
    CGPoint(x: point.x, y: primaryScreenHeight - point.y)
  }
}
