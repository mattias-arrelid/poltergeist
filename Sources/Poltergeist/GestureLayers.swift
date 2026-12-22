import AppKit
import PoltergeistCore
import QuartzCore
import SwiftUI

// A demo is played by Core Animation, not by SwiftUI: one round of it is
// handed over as keyframes, and the render server plays it over and over,
// while the app does nothing. Every SwiftUI update of a window advances that
// window's whole view graph and lays it out again: a `TimelineView` playing
// a small preview at 30 frames a second kept a fifth of a core busy, whatever
// it drew (AGENTS.md has the measurements).

/// Keyframes for one round of a demo, timed so that every part playing it
/// is in step.
@MainActor
private enum DemoLoop {
  /// Moments per second handed to Core Animation, which interpolates
  /// between them at the display's own rate.
  static let rate = 60.0

  /// When, in `layer`'s time, the round in progress began, for a demo that
  /// began at `since`.
  static func roundStart(in layer: CALayer, since: Date) -> CFTimeInterval {
    let intoRound = max(0, Date().timeIntervalSince(since))
      .truncatingRemainder(dividingBy: GestureDemo.duration)
    return layer.convertTime(CACurrentMediaTime(), from: nil) - intoRound
  }

  /// Sets `keyPath` of `layer` to the first of `values`, and when they
  /// change, plays them round after round from `start`, one per moment of
  /// `times`. Of a run of one value only its ends are kept.
  static func animate<Value: Equatable>(
    _ layer: CALayer, _ keyPath: String, _ values: [Value], times: [Double],
    start: CFTimeInterval, as object: (Value) -> Any
  ) {
    layer.removeAnimation(forKey: keyPath)
    guard let first = values.first else { return }
    layer.setValue(object(first), forKey: keyPath)
    guard values.contains(where: { $0 != first }) else { return }
    let kept = values.indices.filter { index in
      index == 0 || index == values.count - 1 || values[index] != values[index - 1]
        || values[index] != values[index + 1]
    }
    let animation = CAKeyframeAnimation(keyPath: keyPath)
    animation.values = kept.map { object(values[$0]) }
    animation.keyTimes = kept.map { NSNumber(value: times[$0] / GestureDemo.duration) }
    animation.duration = GestureDemo.duration
    animation.repeatCount = .infinity
    animation.beginTime = start
    animation.isRemovedOnCompletion = false
    layer.add(animation, forKey: keyPath)
  }

  /// The moments of `content`, and when, in `layer`'s time, the round in
  /// progress began: a still scene is one moment.
  static func moments(
    of content: GestureDiagramContent, in layer: CALayer
  ) -> (times: [Double], scenes: [GestureScene], start: CFTimeInterval) {
    switch content {
    case .scene(let scene):
      return ([0], [scene], 0)
    case .demo(let demo, let since):
      let moments = demo.moments(rate: rate)
      return (moments.map(\.time), moments.map(\.scene), roundStart(in: layer, since: since))
    }
  }
}

// MARK: - The windows

/// The windows, the pointer and the press, and a resize's corners
/// (`GestureScene.marks`): a shape layer for each mark.
struct GestureSceneLayers: NSViewRepresentable {
  let content: GestureDiagramContent
  let scale: CGFloat

  func makeNSView(context: Context) -> GestureSceneLayerView { GestureSceneLayerView() }

  func updateNSView(_ view: GestureSceneLayerView, context: Context) {
    view.show(content, scale: scale)
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize, nsView: GestureSceneLayerView, context: Context
  ) -> CGSize? {
    CGSize(width: GestureScene.size.width * scale, height: GestureScene.size.height * scale)
  }
}

final class GestureSceneLayerView: NSView {
  /// Y down, at the picture's opacity.
  private let root = CALayer()
  /// The marks, scaled from the top left corner.
  private let marks = CALayer()
  private var shapes: [CAShapeLayer] = []
  private var content: GestureDiagramContent?
  private var scale: CGFloat = 1

  override init(frame: CGRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.addSublayer(root)
    marks.anchorPoint = .zero
    marks.bounds = CGRect(origin: .zero, size: GestureScene.size)
    root.addSublayer(marks)
    NotificationCenter.default.addObserver(
      self, selector: #selector(systemColorsChanged),
      name: NSColor.systemColorsDidChangeNotification, object: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  /// A picture, not a control: the pointer goes to the view around it, for
  /// its tooltip.
  override func hitTest(_ point: CGPoint) -> NSView? { nil }

  func show(_ content: GestureDiagramContent, scale: CGFloat) {
    guard content != self.content || scale != self.scale else { return }
    self.content = content
    self.scale = scale
    rebuild()
  }

  override func layout() {
    super.layout()
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    root.frame = bounds
    root.isGeometryFlipped = !(layer?.contentsAreFlipped() ?? false)
    CATransaction.commit()
  }

  // The colours are made as the system has them now.
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    rebuild()
  }

  @objc private func systemColorsChanged() { rebuild() }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    rebuild()
  }

  private func rebuild() {
    guard let content else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    let (times, scenes, start) = DemoLoop.moments(of: content, in: root)
    let frames = scenes.map(\.marks)
    let count = frames[0].count
    while shapes.count < count {
      shapes.append(CAShapeLayer())
      marks.addSublayer(shapes[shapes.count - 1])
    }
    while shapes.count > count { shapes.removeLast().removeFromSuperlayer() }
    marks.transform = CATransform3DMakeScale(scale, scale, 1)
    let contentsScale = (window?.backingScaleFactor ?? 2) * scale
    let color = Palette(appearance: effectiveAppearance).color
    func animate<Value: Equatable>(
      _ layer: CALayer, _ keyPath: String, _ values: [Value], as object: (Value) -> Any
    ) {
      DemoLoop.animate(layer, keyPath, values, times: times, start: start, as: object)
    }

    animate(root, "opacity", scenes.map(\.opacity)) { $0 }
    for (index, shape) in shapes.enumerated() {
      let marks = frames.map { $0[index] }
      // What does not change within a demo (`everySceneHasTheSameMarks`).
      shape.contentsScale = contentsScale
      shape.lineDashPattern =
        marks[0].dash.isEmpty ? nil : marks[0].dash.map { NSNumber(value: $0) }
      shape.lineJoin = marks[0].roundJoins ? .round : .miter
      animate(shape, "path", marks.map(\.shape)) { Self.path($0) }
      animate(shape, "fillColor", marks.map(\.fill)) { color($0) }
      animate(shape, "strokeColor", marks.map(\.stroke)) { color($0) }
      animate(shape, "lineWidth", marks.map(\.lineWidth)) { $0 }
      animate(shape, "opacity", marks.map(\.opacity)) { $0 }
    }
  }

  private static func path(_ shape: GestureMark.Shape) -> CGPath {
    switch shape {
    case .roundedRect(let rect, let radius):
      // Core Animation only interpolates paths of the same elements: never
      // a radius of 0, which makes a plain rectangle, nor one too large
      // for the rectangle, which Core Graphics refuses.
      let rect = rect.standardized
      let radius = max(0.001, min(radius, rect.width / 2, rect.height / 2))
      return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    case .ellipse(let rect):
      return CGPath(ellipseIn: rect, transform: nil)
    case .polyline(let points, let closed):
      let path = CGMutablePath()
      path.addLines(between: points)
      if closed { path.closeSubpath() }
      return path
    }
  }
}

/// The colours of `GestureMark.Paint`, as the system has them now.
private struct Palette {
  let appearance: NSAppearance

  func color(_ paint: GestureMark.Paint) -> CGColor {
    var color = CGColor.clear
    appearance.performAsCurrentDrawingAppearance {
      let system: NSColor
      var opacity = 1.0
      switch paint {
      case .none: return
      case .accent(let alpha): (system, opacity) = (.controlAccentColor, alpha)
      case .secondaryLabel(let alpha): (system, opacity) = (.secondaryLabelColor, alpha)
      case .textBackground: system = .textBackgroundColor
      case .separator: system = .separatorColor
      case .quinaryLabel:
        // The macOS 27 SDK renamed it, deprecating the old name; the macOS 26
        // SDK, which CodeQL's build uses (codeql.yml), has only the old one.
        // Swift 6.4 is the compiler of the 27 SDK. Once CodeQL builds with
        // it, keep the first branch only.
        #if compiler(>=6.4)
          system = .quinaryLabelColor
        #else
          system = .quinaryLabel
        #endif
      case .tertiaryLabel: system = .tertiaryLabelColor
      case .quaternaryLabel: system = .quaternaryLabelColor
      case .black: system = .black
      case .white: system = .white
      }
      color = system.cgColor.copy(alpha: system.cgColor.alpha * opacity) ?? system.cgColor
    }
    return color
  }
}

// MARK: - The keys

/// The keys of a demo being played. SwiftUI draws them twice, every cap
/// unlit and every cap lit, and again only for another gesture; each cap of
/// the lit drawing shows through a mask as far as it is lit at each moment,
/// and of the unlit one as far as it is not. A title shows in the unlit one.
struct GestureKeysLayers: NSViewRepresentable {
  let demo: GestureDemo
  let since: Date

  func makeNSView(context: Context) -> GestureKeysLayerView { GestureKeysLayerView() }

  func updateNSView(_ view: GestureKeysLayerView, context: Context) {
    view.show(demo, since: since)
  }
}

final class GestureKeysLayerView: NSView {
  private let unlit = MaskedKeys()
  private let lit = MaskedKeys()
  private var played: (demo: GestureDemo, since: Date)?
  /// Where each title and cap is, as SwiftUI laid out the unlit drawing.
  private var parts: [GestureKeysPart: CGRect] = [:]
  /// What the masks were last made for.
  private var built: Built?

  private struct Built: Equatable {
    let demo: GestureDemo
    let since: Date
    let parts: [GestureKeysPart: CGRect]
    let size: CGSize
  }

  override init(frame: CGRect) {
    super.init(frame: frame)
    addSubview(unlit)
    addSubview(lit)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override func hitTest(_ point: CGPoint) -> NSView? { nil }

  func show(_ demo: GestureDemo, since: Date) {
    if played?.demo != demo {
      let scene = demo.scene(at: GestureDemo.stillTime)
      unlit.host.rootView = KeysDrawing(scene: scene.allCaps(lit: false)) { [weak self] parts in
        self?.parts = parts
        self?.rebuild()
      }
      lit.host.rootView = KeysDrawing(scene: scene.allCaps(lit: true), onLayout: nil)
    }
    played = (demo, since)
    rebuild()
  }

  override func layout() {
    super.layout()
    unlit.frame = bounds
    lit.frame = bounds
    rebuild()
  }

  private func rebuild() {
    guard let played else { return }
    let wanted = Built(
      demo: played.demo, since: played.since, parts: parts, size: bounds.size)
    guard wanted != built else { return }
    built = wanted
    let (times, scenes, _) = DemoLoop.moments(
      of: .demo(played.demo, since: played.since), in: unlit.mask)
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    for keys in [unlit, lit] {
      let isLit = keys === lit
      let start = DemoLoop.roundStart(in: keys.mask, since: played.since)
      keys.mask.frame = keys.bounds
      keys.mask.isGeometryFlipped = !(keys.layer?.contentsAreFlipped() ?? false)
      keys.mask.sublayers = parts.map { part, frame in
        let piece = CALayer()
        piece.frame = frame
        piece.backgroundColor = .black
        let shown: [Double] =
          switch part {
          case .title: [isLit ? 0 : 1]
          case .cap(let cap): scenes.map { isLit ? $0.lit(cap) : 1 - $0.lit(cap) }
          }
        DemoLoop.animate(piece, "opacity", shown, times: times, start: start) { $0 }
        return piece
      }
    }
  }
}

/// One drawing of the keys, seen through its mask.
private final class MaskedKeys: NSView {
  let host = NSHostingView(rootView: KeysDrawing(scene: .idle, onLayout: nil))
  let mask = CALayer()

  override init(frame: CGRect) {
    super.init(frame: frame)
    wantsLayer = true
    // Sized by the keys laid out around it (`GestureDiagramParts.keys`).
    host.sizingOptions = []
    addSubview(host)
    layer?.mask = mask
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override func layout() {
    super.layout()
    host.frame = bounds
  }
}

/// The keys, saying where their parts are laid out.
private struct KeysDrawing: View {
  let scene: GestureScene
  let onLayout: (([GestureKeysPart: CGRect]) -> Void)?

  var body: some View {
    GestureKeys(scene: scene)
      .onPreferenceChange(GestureKeysPart.Frames.self) { frames in
        MainActor.assumeIsolated { onLayout?(frames) }
      }
  }
}

extension GestureScene {
  /// The same keys, press and commands, every cap lit or none.
  fileprivate func allCaps(lit: Bool) -> GestureScene {
    var scene = self
    scene.keysHeld = lit
    scene.isPressed = lit
    scene.commands = commands.map { Command($0.phase, lit: lit ? 1 : 0) }
    return scene
  }
}
