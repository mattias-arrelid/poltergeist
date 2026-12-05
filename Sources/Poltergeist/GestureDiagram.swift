import AppKit
import PoltergeistCore
import SwiftUI

/// A picture of a gesture, in two parts: `GestureKeys`, what the hands do
/// and what runs (the five keys, the press, the begin and end commands), and
/// `GestureSceneView`, the window, the pointer, and for a resize the corner
/// that follows the pointer (filled dot) and the point that stays put (ring).
/// The one drawing of a gesture: Settings shows the selected gesture's demo,
/// the inspector the gesture in progress, or else the last one's demo
/// (`InspectorState.diagram`).
///
/// This view plays the content and hands each moment to `layout`, which
/// places the two parts: so they stay in step wherever they are. Without a
/// layout they are stacked, the keys above. The layout puts the legend
/// (`content.legend`) on the drawing as its tooltip.
struct GestureDiagram<Layout: View>: View {
  let content: GestureDiagramContent
  @ViewBuilder let layout: (GestureScene) -> Layout

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// Absent where nothing provides it: in renders, and in tests.
  @Environment(GestureActivity.self) private var activity: GestureActivity?

  /// Smooth enough for a small drawing, and half the work of every frame.
  private static var frameInterval: TimeInterval { 1.0 / 30 }

  var body: some View {
    Group {
      switch content {
      case .scene(let scene):
        layout(scene)
      case .demo(let demo, _) where reduceMotion || GestureDiagramContent.isFrozen:
        layout(demo.scene(at: GestureDemo.stillTime))
      case .demo(let demo, let since):
        // Held still while a gesture runs: the main thread then has pointer
        // events to keep up with, and nobody watches a preview meanwhile.
        TimelineView(
          .animation(minimumInterval: Self.frameInterval, paused: activity?.isRunning ?? false)
        ) { context in
          layout(demo.scene(at: context.date.timeIntervalSince(since)))
        }
      }
    }
  }
}

extension GestureDiagram where Layout == StackedDiagram {
  /// The keys above the scene.
  init(content: GestureDiagramContent, scale: CGFloat = 1) {
    self.init(content: content) {
      StackedDiagram(scene: $0, scale: scale, legend: content.legend)
    }
  }
}

/// What a diagram shows.
enum GestureDiagramContent: Equatable {
  /// One still picture.
  case scene(GestureScene)
  /// Played in a loop, from its beginning at `since`: when it came into
  /// view, so that it is not first seen halfway through.
  case demo(GestureDemo, since: Date)

  /// Set while rendering into files: a demo shows its still, so that the
  /// pictures are the same every time.
  @MainActor static var isFrozen = false
}

/// The keys above the scene, as the inspector shows them. Only the scene is
/// scaled: the keys' text stays at a size that can be read.
struct StackedDiagram: View {
  let scene: GestureScene
  let scale: CGFloat
  let legend: String

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      GestureKeys(scene: scene)
      GestureSceneView(scene: scene, scale: scale)
    }
    .help(legend)
  }
}

/// Whether a gesture is running. The gesture controller sets it as one
/// begins and ends (only then, not at pointer rate), and the demos hold still
/// meanwhile.
@MainActor
@Observable
final class GestureActivity {
  var isRunning = false
}

/// The keys as the settings window lists them, the press, and the begin
/// and end commands, in three titled sections like the settings window's
/// rows for them: outlined where the gesture does not use one, else grey,
/// and filled with the tint while held, or as its commands start.
///
/// At the system's own text sizes, wherever it is: the title as a row's
/// description (11 points), the caps as body text (13). Never scaled down.
struct GestureKeys: View {
  let scene: GestureScene

  private var tint: Color { scene.isActive ? .accentColor : .secondary }

  var body: some View {
    HStack(alignment: .top, spacing: 16) {
      section("Keys") {
        ForEach(ModifierSet.ordered, id: \.name) { entry in
          let isUsed = scene.keys.contains(entry.modifier)
          cap(
            Text(ModifierSet.keyCaps[entry.modifier] ?? entry.name), isUsed: isUsed,
            lit: isUsed && scene.keysHeld ? 1 : 0)
        }
      }
      section("Press") {
        // Poltergeist's own press is lit softly: it is not the user's.
        cap(
          Text(Image(systemName: "computermouse")), isUsed: scene.press != .none,
          lit: scene.isPressed ? 1 : 0, isSoft: scene.press == .virtual)
      }
      section("Commands") {
        ForEach(GestureEvent.Phase.allCases, id: \.self) { phase in
          let command = scene.commands.first { $0.phase == phase }
          cap(
            Text("\(Image(systemName: "terminal")) \(phase.displayName)"), isWord: true,
            isUsed: command != nil, lit: command?.lit ?? 0)
        }
      }
    }
    // Its own size, whatever room it is offered: a cap never wraps.
    .fixedSize()
    // A picture of what the rows of the form say in words.
    .accessibilityHidden(true)
  }

  private func section(_ title: String, @ViewBuilder caps: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.subheadline).foregroundStyle(.secondary)
      HStack(spacing: 3) { caps() }
    }
  }

  /// The label decides the cap's size (at least square), the shape is
  /// behind it and the text over it, unlit and lit, crossfading.
  private func cap(
    _ label: Text, isWord: Bool = false, isUsed: Bool, lit: Double, isSoft: Bool = false
  ) -> some View {
    let shape = RoundedRectangle(cornerRadius: 5)
    // A word a little smaller than a key cap's symbol, which is at body size,
    // so that two words fit beside the keys.
    let font: Font = isWord ? .callout.weight(.medium) : .body.weight(.medium)
    return label.font(font)
      .padding(.horizontal, 5)
      .frame(minWidth: Self.side, minHeight: Self.side)
      .hidden()
      .background {
        if isUsed {
          shape.fill(Color(nsColor: .quaternaryLabelColor))
          shape.fill(isSoft ? tint.opacity(0.25) : tint).opacity(lit)
        } else {
          shape.strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        }
      }
      .overlay {
        if isUsed {
          label.font(font).foregroundStyle(.secondary).opacity(1 - lit)
          label.font(font).foregroundStyle(isSoft ? tint : .white).opacity(lit)
        } else {
          label.font(font).foregroundStyle(.tertiary)
        }
      }
  }

  /// A cap's least width and its height.
  private static let side: CGFloat = 24
}

/// The window, the other one, the pointer and the press, and a resize's
/// corners. The scene fades between rounds of a demo.
struct GestureSceneView: View {
  let scene: GestureScene
  var scale: CGFloat = 1

  /// The pointer's arrow, hot spot at the origin.
  private static let arrow: Path = {
    var path = Path()
    path.addLines([
      CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 16.5), CGPoint(x: 4.2, y: 12.6),
      CGPoint(x: 6.9, y: 18.6), CGPoint(x: 9.6, y: 17.4), CGPoint(x: 7, y: 11.6),
      CGPoint(x: 12.6, y: 11.6),
    ])
    path.closeSubpath()
    return path.applying(CGAffineTransform(scaleX: 0.75, y: 0.75))
  }()

  var body: some View {
    Canvas { context, _ in
      let tint: Color = scene.isActive ? .accentColor : .secondary
      context.opacity = scene.opacity
      context.scaleBy(x: scale, y: scale)

      // The screen, behind everything.
      if let screen = scene.screen {
        let path = Path(roundedRect: screen, cornerRadius: 3)
        context.fill(path, with: .style(.quinary))
        context.stroke(path, with: .style(.tertiary), lineWidth: 1)
      }
      // The other window, below ours once ours is in front, else above it.
      if scene.isInFront, let other = scene.other { drawWindow(other, in: context, tint: nil) }
      drawWindow(scene.window, in: context, tint: scene.keysHeld || !scene.isActive ? tint : nil)
      // A press is on the window it holds, so a window in front covers it;
      // the pointer itself is above everything, as on the screen.
      if let pointer = scene.pointer { drawPress(at: pointer, in: context, tint: tint) }
      if !scene.isInFront, let other = scene.other { drawWindow(other, in: context, tint: nil) }

      if let anchor = scene.anchor, let dragged = scene.dragged {
        var line = Path()
        line.move(to: anchor)
        line.addLine(to: dragged)
        context.stroke(
          line, with: .color(tint.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        context.stroke(
          Path(ellipseIn: circle(at: anchor, radius: 4)), with: .color(tint), lineWidth: 1.5)
        context.fill(Path(ellipseIn: circle(at: dragged, radius: 4.5)), with: .color(tint))
      }
      if let pointer = scene.pointer { drawPointer(at: pointer, in: context) }
    }
    // A drawing, not a layout: the one fixed size in the windows.
    .frame(width: GestureScene.size.width * scale, height: GestureScene.size.height * scale)
    // A picture of what the words around it say.
    .accessibilityHidden(true)
  }

  private func circle(at point: CGPoint, radius: CGFloat) -> CGRect {
    CGRect(x: point.x - radius, y: point.y - radius, width: 2 * radius, height: 2 * radius)
  }

  /// A window with a title bar; outlined in `tint` while the gesture's keys
  /// make all of it the handle.
  private func drawWindow(_ frame: CGRect, in context: GraphicsContext, tint: Color?) {
    let shape = Path(roundedRect: frame, cornerRadius: 5)
    context.fill(shape, with: .color(Color(nsColor: .textBackgroundColor)))
    if let tint { context.fill(shape, with: .color(tint.opacity(0.08))) }
    var bar = Path()
    bar.move(to: CGPoint(x: frame.minX, y: frame.minY + 12))
    bar.addLine(to: CGPoint(x: frame.maxX, y: frame.minY + 12))
    context.stroke(bar, with: .color(Color(nsColor: .separatorColor)), lineWidth: 1)
    for index in 0..<3 where frame.width > 30 {
      let dot = circle(
        at: CGPoint(x: frame.minX + 7 + 6 * CGFloat(index), y: frame.minY + 6), radius: 2)
      context.fill(Path(ellipseIn: dot), with: .style(.quaternary))
    }
    for (row, fraction) in [0.7, 0.5].enumerated() where frame.height > 34 {
      let line = CGRect(
        x: frame.minX + 8, y: frame.minY + 20 + 9 * CGFloat(row),
        width: (frame.width - 16) * fraction, height: 4)
      context.fill(Path(roundedRect: line, cornerRadius: 2), with: .style(.quaternary))
    }
    context.stroke(
      shape,
      with: tint.map { .color($0.opacity(0.8)) } ?? .color(Color(nsColor: .separatorColor)),
      lineWidth: tint == nil ? 1 : 1.5)
  }

  /// A press, around the pointer: filled for the user's own, a dashed ring
  /// for the one Poltergeist holds.
  private func drawPress(at point: CGPoint, in context: GraphicsContext, tint: Color) {
    guard scene.isPressed else { return }
    let dot = Path(ellipseIn: circle(at: point, radius: 9))
    switch scene.press {
    case .real: context.fill(dot, with: .color(tint.opacity(0.3)))
    case .virtual:
      context.stroke(dot, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, dash: [2.5, 2]))
    case .none: break
    }
  }

  private func drawPointer(at point: CGPoint, in context: GraphicsContext) {
    let arrow = Self.arrow.offsetBy(dx: point.x, dy: point.y)
    context.fill(arrow, with: .color(.black))
    context.stroke(arrow, with: .color(.white), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
  }
}
