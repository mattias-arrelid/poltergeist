import AppKit
import PoltergeistCore
import QuartzCore

// A demo is played by Core Animation, not by the app: one round of it is
// handed over as keyframes, and the render server plays it over and over,
// while the app does nothing. (Played by a SwiftUI `TimelineView` at 30
// frames a second, when the windows were SwiftUI, a small preview kept a
// fifth of a core busy, whatever it drew: AGENTS.md has the measurements.)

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

/// The keys as the settings window lists them, the press, and the begin
/// and end commands, in three titled sections like the settings window's
/// rows for them: outlined where the gesture does not use one, else grey,
/// and filled with the tint while held, or as its commands start.
///
/// At the system's own text sizes, wherever it is: the title as a row's
/// description (11 points), the caps as body text (13). Never scaled.
///
/// Layers: each cap is its shape, the tint over it, and its label twice,
/// unlit and lit. Of a demo only the opacities change, and Core Animation
/// plays those; the layers are made again only for other caps or colours.
final class GestureKeysView: NSView {
  /// One cap, where it is and what it says.
  private struct Cap {
    let cap: GestureCap
    let frame: CGRect
    let label: (NSColor) -> NSAttributedString
    let size: CGSize
  }

  /// A cap's layers that change while it is played.
  private struct Lit {
    let cap: GestureCap
    let glow: CALayer
    let unlit: CALayer
    let lit: CALayer
  }

  /// What the layers were made for.
  private struct Built: Equatable {
    let used: [Bool]
    let isSoft: Bool
    let isActive: Bool
    let appearance: NSAppearance.Name
    let scale: CGFloat
  }

  private let caps: [Cap]
  private let titles: [(text: NSAttributedString, frame: CGRect)]
  /// Its own size, whatever room it is offered: a cap never wraps.
  let size: CGSize
  private var content: GestureDiagramContent?
  private var built: Built?
  private var lit: [Lit] = []

  /// A cap's least width and its height.
  private static let side: CGFloat = 24
  private static let radius: CGFloat = 5
  private static let padding: CGFloat = 5
  private static let capSpacing: CGFloat = 3
  private static let titleSpacing: CGFloat = 4
  private static let sectionSpacing: CGFloat = 16

  override init(frame: CGRect) {
    let titleFont = TextStyle.description.font
    // A word a little smaller than a key cap's symbol, which is at body
    // size, so that two words fit beside the keys.
    let keyFont = NSFont.systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
    let wordFont = NSFont.systemFont(
      ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .medium)
    func text(_ string: String, _ font: NSFont) -> (NSColor) -> NSAttributedString {
      { NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: $0]) }
    }
    func symbol(_ name: String, _ font: NSFont, then word: String = "")
      -> (NSColor) -> NSAttributedString
    {
      { colour in
        let label = NSMutableAttributedString()
        let configuration = NSImage.SymbolConfiguration(pointSize: font.pointSize, weight: .medium)
          .applying(.init(paletteColors: [colour]))
        if let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
          .withSymbolConfiguration(configuration)
        {
          let attachment = NSTextAttachment()
          attachment.image = image
          label.append(NSAttributedString(attachment: attachment))
        }
        if !word.isEmpty { label.append(text(" " + word, font)(colour)) }
        label.addAttribute(
          .font, value: font, range: NSRange(location: 0, length: label.length))
        return label
      }
    }
    let sections: [(title: String, caps: [(GestureCap, (NSColor) -> NSAttributedString)])] = [
      (
        "Keys",
        ModifierSet.ordered.map {
          (.key($0.modifier), text(ModifierSet.keyCaps[$0.modifier] ?? $0.name, keyFont))
        }
      ),
      ("Press", [(.press, symbol("computermouse", keyFont))]),
      (
        "Commands",
        GestureEvent.Phase.allCases.map {
          (.command($0), symbol("terminal", wordFont, then: $0.displayName))
        }
      ),
    ]
    // Laid out here, once: titles along the top, each section's caps under
    // its title. The view's own coordinates, y up.
    let titleHeight = ceil(titleFont.ascender - titleFont.descender + titleFont.leading)
    var caps: [Cap] = []
    var titles: [(text: NSAttributedString, frame: CGRect)] = []
    var x: CGFloat = 0
    for section in sections {
      let title = NSAttributedString(
        string: section.title,
        attributes: [.font: titleFont, .foregroundColor: NSColor.secondaryLabelColor])
      let titleWidth = ceil(title.size().width)
      titles.append(
        (
          title,
          CGRect(x: x, y: Self.side + Self.titleSpacing, width: titleWidth, height: titleHeight)
        ))
      var capX = x
      for (cap, label) in section.caps {
        let labelSize = label(.labelColor).size()
        let width = max(Self.side, ceil(labelSize.width) + 2 * Self.padding)
        caps.append(
          Cap(
            cap: cap, frame: CGRect(x: capX, y: 0, width: width, height: Self.side),
            label: label, size: labelSize))
        capX += width + Self.capSpacing
      }
      x = max(x + titleWidth, capX - Self.capSpacing) + Self.sectionSpacing
    }
    self.caps = caps
    self.titles = titles
    size = CGSize(
      width: x - Self.sectionSpacing, height: Self.side + Self.titleSpacing + titleHeight)
    super.init(frame: frame)
    wantsLayer = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(systemColorsChanged),
      name: NSColor.systemColorsDidChangeNotification, object: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  /// A picture, not a control: the pointer goes to the view around it, for
  /// its tooltip.
  override func hitTest(_ point: CGPoint) -> NSView? { nil }

  override var intrinsicContentSize: NSSize { size }

  func show(_ content: GestureDiagramContent) {
    guard content != self.content else { return }
    self.content = content
    update()
  }

  // The colours are made as the system has them now.
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    update()
  }

  @objc private func systemColorsChanged() {
    built = nil
    update()
  }

  override func viewDidChangeBackingProperties() {
    super.viewDidChangeBackingProperties()
    update()
  }

  private func update() {
    guard let content, let layer else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    let (times, scenes, start) = DemoLoop.moments(of: content, in: layer)
    let scene = scenes[0]
    let wanted = Built(
      used: caps.map { scene.uses($0.cap) }, isSoft: scene.press == .virtual,
      isActive: scene.isActive,
      appearance: effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) ?? .aqua,
      scale: window?.backingScaleFactor ?? 2)
    if wanted != built {
      built = wanted
      build(wanted, in: layer)
    }
    for cap in lit {
      let shown = scenes.map { $0.lit(cap.cap) }
      DemoLoop.animate(cap.glow, "opacity", shown, times: times, start: start) { $0 }
      DemoLoop.animate(cap.lit, "opacity", shown, times: times, start: start) { $0 }
      DemoLoop.animate(cap.unlit, "opacity", shown.map { 1 - $0 }, times: times, start: start) {
        $0
      }
    }
  }

  private func build(_ built: Built, in layer: CALayer) {
    layer.sublayers = nil
    lit = []
    let appearance = effectiveAppearance
    func colour(_ colour: NSColor) -> CGColor {
      var resolved = CGColor.clear
      appearance.performAsCurrentDrawingAppearance { resolved = colour.cgColor }
      return resolved
    }
    func image(_ text: NSAttributedString, _ size: CGSize, in frame: CGRect) -> CALayer {
      let piece = CALayer()
      piece.frame = frame
      piece.contentsScale = built.scale
      piece.contents = Self.image(
        of: text, size: size, in: frame.size, scale: built.scale, appearance: appearance)
      layer.addSublayer(piece)
      return piece
    }
    for title in titles { _ = image(title.text, title.text.size(), in: title.frame) }
    let tint: NSColor = built.isActive ? .controlAccentColor : .secondaryLabelColor
    for (cap, isUsed) in zip(caps, built.used) {
      let shape = CAShapeLayer()
      shape.frame = cap.frame
      shape.contentsScale = built.scale
      let bounds = CGRect(origin: .zero, size: cap.frame.size)
      guard isUsed else {
        // Outlined, inside its edge.
        shape.path = CGPath(
          roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: Self.radius - 0.5,
          cornerHeight: Self.radius - 0.5, transform: nil)
        shape.fillColor = nil
        shape.strokeColor = colour(.separatorColor)
        layer.addSublayer(shape)
        _ = image(cap.label(.tertiaryLabelColor), cap.size, in: cap.frame)
        continue
      }
      let path = CGPath(
        roundedRect: bounds, cornerWidth: Self.radius, cornerHeight: Self.radius, transform: nil)
      shape.path = path
      shape.fillColor = colour(.quaternaryLabelColor)
      layer.addSublayer(shape)
      // Poltergeist's own press is lit softly: it is not the user's.
      let isSoft = built.isSoft && cap.cap == .press
      let glow = CAShapeLayer()
      glow.frame = cap.frame
      glow.path = path
      glow.fillColor = colour(isSoft ? tint.withAlphaComponent(0.25) : tint)
      layer.addSublayer(glow)
      lit.append(
        Lit(
          cap: cap.cap, glow: glow,
          unlit: image(cap.label(.secondaryLabelColor), cap.size, in: cap.frame),
          lit: image(cap.label(isSoft ? tint : .white), cap.size, in: cap.frame)))
    }
  }

  /// `text`, in the middle of a picture of `size`.
  private static func image(
    of text: NSAttributedString, size textSize: CGSize, in size: CGSize, scale: CGFloat,
    appearance: NSAppearance
  ) -> CGImage? {
    guard
      let context = CGContext(
        data: nil, width: Int((size.width * scale).rounded(.up)),
        height: Int((size.height * scale).rounded(.up)), bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.scaleBy(x: scale, y: scale)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    appearance.performAsCurrentDrawingAppearance {
      text.draw(
        at: CGPoint(
          x: ((size.width - textSize.width) / 2).rounded(),
          y: ((size.height - textSize.height) / 2).rounded()))
    }
    NSGraphicsContext.restoreGraphicsState()
    return context.makeImage()
  }
}
