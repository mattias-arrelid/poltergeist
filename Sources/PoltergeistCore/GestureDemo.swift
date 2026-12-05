import CoreGraphics

/// One picture of a gesture, as the gesture diagram draws it: in Settings,
/// for the selected gesture, and in the inspector, for the last gesture
/// (both played in a loop by `GestureDemo`) and for the gesture in progress
/// (`live`).
///
/// In a space of `size`, y growing downwards.
public struct GestureScene: Equatable, Sendable {
  /// What kind of press the gesture has.
  public enum PressKind: Equatable, Sendable {
    case none
    /// The user's own: a held press, or a native move's.
    case real
    /// Poltergeist's, held for the user.
    case virtual
  }

  /// An event the gesture has commands for.
  public struct Command: Equatable, Sendable {
    public var phase: GestureEvent.Phase
    /// 1 as its commands start, fading to 0.
    public var lit: Double

    public init(_ phase: GestureEvent.Phase, lit: Double = 0) {
      self.phase = phase
      self.lit = lit
    }
  }

  /// The events `gesture` has commands for (ones with something to run),
  /// in order.
  public static func commandPhases(of gesture: WindowGesture) -> [GestureEvent.Phase] {
    GestureEvent.Phase.allCases.filter { !gesture.commands(on: $0).isEmpty }
  }

  /// The space the windows are drawn in.
  public static let size = CGSize(width: 220, height: 112)

  /// The window the gesture acts on.
  public var window: CGRect
  /// Live only: the screen the window began on, drawn behind it, so that
  /// the window shows where it is on it, at its true size.
  public var screen: CGRect?
  /// Another window, partly over this one until it is brought to the front.
  public var other: CGRect?
  /// Whether the window is in front of `other`.
  public var isInFront = false
  public var pointer: CGPoint?
  public var press = PressKind.none
  public var isPressed = false
  /// The gesture's keys, and whether they are held.
  public var keys: ModifierSet = []
  public var keysHeld = false
  /// Resize only: the corner that follows the pointer, and the point that
  /// stays in place.
  public var dragged: CGPoint?
  public var anchor: CGPoint?
  /// Whether the point that stays in place is the window's center (a
  /// symmetric resize), rather than a corner.
  public var isAroundCenter = false
  /// The events the gesture has commands for, in order, each with how lit
  /// it is: 1 as its commands start, fading to 0.
  public var commands: [Command] = []
  /// Whether there is a gesture to show: before the first one, the inspector
  /// shows just a window, in grey.
  public var isActive = true
  /// Of the whole picture: the demo fades out and back in between rounds.
  public var opacity = 1.0

  public init(window: CGRect) {
    self.window = window
  }

  /// Before any gesture: a window, nothing else.
  public static let idle: GestureScene = {
    var scene = GestureScene(window: CGRect(x: 50, y: 18, width: 120, height: 76))
    scene.isActive = false
    return scene
  }()

  /// The kind of press `gesture` has.
  public static func pressKind(of gesture: WindowGesture) -> PressKind {
    if gesture.requiresPress { return .real }
    return gesture.press == .virtual ? .virtual : .none
  }

  /// The gesture in progress, from what the driver reports, in screen
  /// coordinates (any space, y down): the screen the window began on, and
  /// the window on it, at one scale for the whole gesture, so that the
  /// window keeps its size in the picture as it moves. Only a window taken
  /// off that screen makes the picture take in more. Without a screen, an
  /// area three times the window's size around where it began stands in.
  public static func live(
    gesture: WindowGesture, corner: Corner?, start: CGRect, frame: CGRect, pointer: CGPoint,
    screen: CGRect?
  ) -> GestureScene {
    let stage = screen ?? start.insetBy(dx: -start.width, dy: -start.height)
    let bounds = stage.union(frame)
    let area = CGRect(origin: .zero, size: size).insetBy(dx: 10, dy: 10)
    let scale = min(
      area.width / max(bounds.width, 1), area.height / max(bounds.height, 1))
    let origin = CGPoint(
      x: area.midX - bounds.midX * scale, y: area.midY - bounds.midY * scale)
    func map(_ point: CGPoint) -> CGPoint {
      CGPoint(x: origin.x + point.x * scale, y: origin.y + point.y * scale)
    }
    func map(_ rect: CGRect) -> CGRect {
      CGRect(
        origin: map(rect.origin),
        size: CGSize(
          width: rect.width * scale, height: rect.height * scale))
    }

    var scene = GestureScene(window: map(frame))
    scene.screen = screen.map(map)
    scene.isInFront = true
    scene.pointer = map(pointer)
    scene.press = pressKind(of: gesture)
    scene.isPressed = scene.press != .none
    scene.keys = gesture.modifiers
    scene.keysHeld = true
    // Not lit: when they ran is not reported here.
    scene.commands = commandPhases(of: gesture).map { Command($0) }
    if let corner {
      scene.anchor = map(ResizeGeometry.anchor(of: start, corner: corner, mode: gesture.resizeMode))
      scene.isAroundCenter = gesture.resizeMode == .symmetric
      scene.dragged = map(
        CGPoint(
          x: corner.isLeft ? frame.minX : frame.maxX, y: corner.isTop ? frame.minY : frame.maxY))
    }
    return scene
  }
}

/// What a gesture does, acted out over and over: the keys go down, the
/// press where the gesture has one, the pointer moves and the window moves
/// or resizes with it, by Poltergeist's own geometry; then everything is let
/// go, and the picture fades out and back in, where it began.
///
/// The window starts partly behind another one, so that bringing it to the
/// front shows. The pointer starts in the window's lower left quarter: a
/// resize from the bottom-right corner shows that it is not the nearest one.
public struct GestureDemo: Equatable, Sendable {
  public let gesture: WindowGesture
  /// Resize only: the corner that follows the pointer.
  public let corner: Corner?

  /// The window, and the one partly over it.
  static let window = CGRect(x: 86, y: 32, width: 84, height: 54)
  static let other = CGRect(x: 24, y: 10, width: 80, height: 52)
  /// How far the pointer goes: a move goes up and left, over the other
  /// window; a resize outwards from the corner it drags.
  static let moveBy = CGVector(dx: -40, dy: -14)
  static let resizeBy = CGSize(width: 26, height: 16)

  // The timeline, in seconds.
  static let fadeIn = 0.3
  static let keysDown = 0.6
  static let pressDown = 0.9
  /// The gesture begins with the pointer's first movement, never on a key.
  static let begin = 1.1
  static let arrive = 2.4
  static let pressUp = 3.0
  static let keysUp = 3.3
  static let fadeOut = 4.2
  /// How long a command stays fully lit after it starts, then fades.
  static let commandHold = 0.4
  static let commandFade = 0.5
  public static let duration = 4.6
  /// The moment shown where nothing moves (reduced motion, rendering):
  /// arrived, with the keys and any press still held.
  public static let stillTime = 2.8
  /// The moment shown for a gesture that is switched off: before anything
  /// happens, faded in, nothing held, the window where it starts. It does
  /// not look like it will move a window, because it will not.
  public static let restTime = fadeIn

  /// - Parameter corner: for a gesture that resizes from the nearest corner,
  ///   which one; the bottom-left one if not given. A gesture that resizes
  ///   from the bottom-right corner always drags that.
  public init(gesture: WindowGesture, nearestCorner corner: Corner? = nil) {
    self.gesture = gesture
    if gesture.operation != .resize {
      self.corner = nil
    } else if gesture.resizeFromNearestCorner {
      self.corner = corner ?? .bottomLeft
    } else {
      self.corner = .bottomRight
    }
  }

  /// Where the pointer starts: in the quarter of the corner it drags, or else
  /// the lower left one.
  var startPointer: CGPoint {
    let quarter = gesture.resizeFromNearestCorner ? (corner ?? .bottomLeft) : .bottomLeft
    let window = Self.window
    return CGPoint(
      x: quarter.isLeft ? window.minX + 22 : window.maxX - 22,
      y: quarter.isTop ? window.minY + 14 : window.maxY - 14)
  }

  /// The pointer's whole movement.
  var translation: CGVector {
    guard let corner else { return Self.moveBy }
    return CGVector(
      dx: corner.isLeft ? -Self.resizeBy.width : Self.resizeBy.width,
      dy: corner.isTop ? -Self.resizeBy.height : Self.resizeBy.height)
  }

  /// The scene at `time`, in seconds from any start: the demo repeats.
  public func scene(at time: Double) -> GestureScene {
    let t = time.truncatingRemainder(dividingBy: Self.duration)
    let now = t < 0 ? t + Self.duration : t
    let progress = Self.ease((now - Self.begin) / (Self.arrive - Self.begin))
    let moved = CGVector(dx: translation.dx * progress, dy: translation.dy * progress)
    let start = Self.window

    var scene = GestureScene(window: frame(movedBy: moved))
    scene.other = Self.other
    scene.pointer = CGPoint(x: startPointer.x + moved.dx, y: startPointer.y + moved.dy)
    let begun = now >= Self.begin
    scene.keys = gesture.modifiers
    scene.keysHeld = now >= Self.keysDown && now < Self.keysUp
    scene.press = GestureScene.pressKind(of: gesture)
    switch scene.press {
    case .none: scene.isPressed = false
    case .real: scene.isPressed = now >= Self.pressDown && now < Self.pressUp
    case .virtual: scene.isPressed = begun && now < Self.keysUp
    }
    // A native move's press reaches the window, which a click brings to the
    // front; Poltergeist's gestures do it as they begin, when asked to.
    if gesture.operation == .nativeMove {
      scene.isInFront = now >= Self.pressDown
    } else {
      scene.isInFront = gesture.bringsToFront && begun
    }
    if let corner {
      scene.anchor = ResizeGeometry.anchor(of: start, corner: corner, mode: gesture.resizeMode)
      scene.isAroundCenter = gesture.resizeMode == .symmetric
      let frame = scene.window
      scene.dragged = CGPoint(
        x: corner.isLeft ? frame.minX : frame.maxX, y: corner.isTop ? frame.minY : frame.maxY)
    }
    scene.commands = GestureScene.commandPhases(of: gesture).map { phase in
      GestureScene.Command(phase, lit: Self.lit(now - (phase == .begin ? Self.begin : end)))
    }
    scene.opacity = min(
      1, now / Self.fadeIn, (Self.duration - now) / (Self.duration - Self.fadeOut))
    return scene
  }

  /// When the gesture ends, and its end commands run: at the release of a
  /// press the user holds, otherwise when the keys come up.
  var end: Double {
    GestureScene.pressKind(of: gesture) == .real ? Self.pressUp : Self.keysUp
  }

  /// How lit a command is, `elapsed` seconds after it started.
  static func lit(_ elapsed: Double) -> Double {
    guard elapsed >= 0 else { return 0 }
    return max(0, min(1, 1 - (elapsed - commandHold) / commandFade))
  }

  /// The window once the pointer has moved by `moved`.
  func frame(movedBy moved: CGVector) -> CGRect {
    guard let corner else { return ResizeGeometry.frame(from: Self.window, movedBy: moved) }
    return ResizeGeometry.frame(
      from: Self.window, dragging: corner, by: moved, mode: gesture.resizeMode)
  }

  /// Unhurried in and out, from 0 to 1; clamped outside.
  static func ease(_ x: Double) -> Double {
    let p = min(1, max(0, x))
    let q = 2 - 2 * p
    return p < 0.5 ? 4 * p * p * p : 1 - q * q * q / 2
  }
}
