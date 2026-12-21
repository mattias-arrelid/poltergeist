import CoreGraphics

/// What a gesture's picture is made of at one moment: the same marks, in
/// the same order and of the same kinds, whatever the scene, so that the app
/// can play a demo as keyframes of each mark, interpolated by Core Animation,
/// and nothing is computed in the app while it plays. A mark that is not in
/// the scene is there all the same, at opacity 0.
///
/// Drawn in the order given, in `GestureScene.size`'s space, y down. The
/// whole picture is at `GestureScene.opacity`.
public struct GestureMark: Equatable, Sendable {
  /// What a mark is filled or outlined with, by the name of the system
  /// colour, which the app makes as the system has it now.
  public enum Paint: Equatable, Sendable {
    case none
    case accent(opacity: Double)
    case secondaryLabel(opacity: Double)
    /// Behind a window's content.
    case textBackground
    case separator
    case quinaryLabel
    case tertiaryLabel
    case quaternaryLabel
    /// The pointer's arrow, as macOS draws it.
    case black
    case white
  }

  public enum Shape: Equatable, Sendable {
    case roundedRect(CGRect, cornerRadius: CGFloat)
    case ellipse(CGRect)
    case polyline([CGPoint], closed: Bool)
  }

  public var shape: Shape
  public var fill = Paint.none
  public var stroke = Paint.none
  public var lineWidth: CGFloat = 1
  /// Lengths of dashes and gaps; empty for a solid line.
  public var dash: [CGFloat] = []
  public var roundJoins = false
  public var opacity = 1.0

  public init(_ shape: Shape) {
    self.shape = shape
  }
}

/// One of the caps `GestureKeys` draws: a key, the press, or an event's
/// commands.
public enum GestureCap: Hashable, Sendable {
  case key(ModifierSet)
  case press
  case command(GestureEvent.Phase)
}

extension GestureScene {
  /// Whether the gesture uses `cap`: drawn filled, else outlined.
  public func uses(_ cap: GestureCap) -> Bool {
    switch cap {
    case .key(let key): keys.contains(key)
    case .press: press != .none
    case .command(let phase): commands.contains { $0.phase == phase }
    }
  }

  /// How lit `cap` is, from 0 to 1: a key while held, the press while
  /// pressed, an event's commands as they start, fading.
  public func lit(_ cap: GestureCap) -> Double {
    guard uses(cap) else { return 0 }
    switch cap {
    case .key: return keysHeld ? 1 : 0
    case .press: return isPressed ? 1 : 0
    case .command(let phase): return commands.first { $0.phase == phase }?.lit ?? 0
    }
  }

  /// The picture's marks, bottom first.
  public var marks: [GestureMark] {
    // The gesture's colour; grey before there is one to show.
    let tint: (Double) -> GestureMark.Paint =
      isActive ? { .accent(opacity: $0) } : { .secondaryLabel(opacity: $0) }
    var marks: [GestureMark] = []

    // The screen, behind everything.
    var screenMark = GestureMark(.roundedRect(screen ?? .zero, cornerRadius: 3))
    screenMark.fill = .quinaryLabel
    screenMark.stroke = .tertiaryLabel
    screenMark.opacity = screen == nil ? 0 : 1
    marks.append(screenMark)

    // The other window is drawn twice, below and above ours, and shown in
    // one place: below once ours is in front.
    let other = self.other ?? .zero
    marks += Self.window(other, outline: nil, isShown: self.other != nil && isInFront)
    marks += Self.window(
      window, outline: keysHeld || !isActive ? tint : nil, isShown: true)

    // A press is on the window it holds, so a window in front covers it.
    var pressMark = GestureMark(.ellipse(Self.circle(at: pointer ?? .zero, radius: 9)))
    switch press {
    case .real: pressMark.fill = tint(0.3)
    case .virtual:
      pressMark.stroke = tint(1)
      pressMark.lineWidth = 1.5
      pressMark.dash = [2.5, 2]
    case .none: break
    }
    pressMark.opacity = isPressed && pointer != nil && press != .none ? 1 : 0
    marks.append(pressMark)

    marks += Self.window(other, outline: nil, isShown: self.other != nil && !isInFront)

    // A resize's corner that follows the pointer, the point that stays,
    // and a dashed line between them.
    let anchor = self.anchor ?? .zero
    let dragged = self.dragged ?? .zero
    let isResizing = self.anchor != nil && self.dragged != nil ? 1.0 : 0
    var line = GestureMark(.polyline([anchor, dragged], closed: false))
    line.stroke = tint(0.6)
    line.dash = [3, 3]
    line.opacity = isResizing
    var ring = GestureMark(.ellipse(Self.circle(at: anchor, radius: 4)))
    ring.stroke = tint(1)
    ring.lineWidth = 1.5
    ring.opacity = isResizing
    var dot = GestureMark(.ellipse(Self.circle(at: dragged, radius: 4.5)))
    dot.fill = tint(1)
    dot.opacity = isResizing
    marks += [line, ring, dot]

    // The pointer, above everything, as on the screen.
    let at = pointer ?? .zero
    var arrow = GestureMark(
      .polyline(Self.arrow.map { CGPoint(x: $0.x + at.x, y: $0.y + at.y) }, closed: true))
    arrow.fill = .black
    arrow.stroke = .white
    arrow.roundJoins = true
    arrow.opacity = pointer == nil ? 0 : 1
    marks.append(arrow)
    return marks
  }

  /// A window with a title bar, its three buttons and two lines of content,
  /// where it is large enough for them; washed and outlined with `outline`
  /// while the gesture's keys make all of it the handle.
  static func window(
    _ frame: CGRect, outline: ((Double) -> GestureMark.Paint)?, isShown: Bool
  ) -> [GestureMark] {
    var marks: [GestureMark] = []
    var body = GestureMark(.roundedRect(frame, cornerRadius: 5))
    body.fill = .textBackground
    marks.append(body)
    var wash = body
    wash.fill = outline?(0.08) ?? .none
    marks.append(wash)
    var bar = GestureMark(
      .polyline(
        [
          CGPoint(x: frame.minX, y: frame.minY + 12), CGPoint(x: frame.maxX, y: frame.minY + 12),
        ], closed: false))
    bar.stroke = .separator
    marks.append(bar)
    for index in 0..<3 {
      var button = GestureMark(
        .ellipse(
          circle(at: CGPoint(x: frame.minX + 7 + 6 * CGFloat(index), y: frame.minY + 6), radius: 2)
        ))
      button.fill = .quaternaryLabel
      button.opacity = frame.width > 30 ? 1 : 0
      marks.append(button)
    }
    for (row, fraction) in [0.7, 0.5].enumerated() {
      let rect = CGRect(
        x: frame.minX + 8, y: frame.minY + 20 + 9 * CGFloat(row),
        width: max(0, (frame.width - 16) * fraction), height: 4)
      var content = GestureMark(.roundedRect(rect, cornerRadius: 2))
      content.fill = .quaternaryLabel
      content.opacity = frame.height > 34 ? 1 : 0
      marks.append(content)
    }
    var edge = body
    edge.fill = .none
    edge.stroke = outline?(0.8) ?? .separator
    edge.lineWidth = outline == nil ? 1 : 1.5
    marks.append(edge)
    if !isShown {
      for index in marks.indices { marks[index].opacity = 0 }
    }
    return marks
  }

  static func circle(at point: CGPoint, radius: CGFloat) -> CGRect {
    CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
  }

  /// The pointer's arrow, hot spot at the origin.
  static let arrow: [CGPoint] = [
    CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 16.5), CGPoint(x: 4.2, y: 12.6),
    CGPoint(x: 6.9, y: 18.6), CGPoint(x: 9.6, y: 17.4), CGPoint(x: 7, y: 11.6),
    CGPoint(x: 12.6, y: 11.6),
  ].map { CGPoint(x: $0.x * 0.75, y: $0.y * 0.75) }
}

extension GestureDemo {
  /// One round of the demo as moments `1 / rate` seconds apart, the last at
  /// its end: what the app hands Core Animation to play, over and over.
  public func moments(rate: Double) -> [(time: Double, scene: GestureScene)] {
    let count = Int((Self.duration * rate).rounded(.up))
    return (0...count).map { index in
      let time = min(Self.duration, Double(index) / rate)
      // The end of a round is the moment before it starts again.
      return (time, scene(at: time == Self.duration ? Self.duration.nextDown : time))
    }
  }
}
