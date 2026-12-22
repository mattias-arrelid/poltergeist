import AppKit
import PoltergeistCore
import SwiftUI

/// A picture of a gesture, in two parts: `GestureKeys`, what the hands do
/// and what runs (the five keys, the press, the begin and end commands), and
/// the windows (`GestureScene.marks`): the window, the pointer, and for a
/// resize the corner that follows the pointer (filled dot) and the point
/// that stays put (ring). The one drawing of a gesture: Settings shows the
/// selected gesture's demo, the inspector the gesture in progress, or else
/// the last one's demo (`InspectorState.diagram`).
///
/// `layout` places the two parts (`GestureDiagramParts`); each plays the
/// content by itself, on the same clock, so they stay in step wherever they
/// are. A demo is played by Core Animation (`GestureLayers.swift` says why),
/// so neither part changes in SwiftUI while it plays. Without a layout the
/// parts are stacked, the keys above. The layout puts the legend
/// (`content.legend`) on the drawing as its tooltip.
struct GestureDiagram<Layout: View>: View {
  let content: GestureDiagramContent
  @ViewBuilder let layout: (GestureDiagramParts) -> Layout

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    layout(GestureDiagramParts(content: shown))
  }

  /// Without motion (Reduce Motion, rendering into files) a demo shows its
  /// still.
  private var shown: GestureDiagramContent {
    if case .demo(let demo, _) = content, reduceMotion || GestureDiagramContent.isFrozen {
      return .scene(demo.scene(at: GestureDemo.stillTime))
    }
    return content
  }
}

extension GestureDiagram where Layout == StackedDiagram {
  /// The keys above the scene.
  init(content: GestureDiagramContent, scale: CGFloat = 1) {
    self.init(content: content) {
      StackedDiagram(parts: $0, scale: scale, legend: content.legend)
    }
  }
}

/// The two parts of a diagram, for a layout to place.
struct GestureDiagramParts {
  fileprivate let content: GestureDiagramContent

  /// The keys, the press and the commands.
  @ViewBuilder var keys: some View {
    switch content {
    case .scene(let scene):
      GestureKeys(scene: scene)
    case .demo(let demo, let since):
      // Laid out by the keys themselves, still and unseen, so that the
      // played ones take their size and their titles' baselines: a row's
      // label lines up with the first.
      GestureKeys(scene: demo.scene(at: GestureDemo.stillTime))
        .hidden()
        .overlay { GestureKeysLayers(demo: demo, since: since) }
    }
  }

  /// The windows, scaled by `scale`: the one fixed size in the windows.
  func windows(scale: CGFloat = 1) -> some View {
    GestureSceneLayers(content: content, scale: scale)
      .frame(width: GestureScene.size.width * scale, height: GestureScene.size.height * scale)
      // A picture of what the words around it say.
      .accessibilityHidden(true)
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
  let parts: GestureDiagramParts
  let scale: CGFloat
  let legend: String

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      parts.keys
      parts.windows(scale: scale)
    }
    .help(legend)
  }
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
          cap(.key(entry.modifier), Text(ModifierSet.keyCaps[entry.modifier] ?? entry.name))
        }
      }
      section("Press") {
        // Poltergeist's own press is lit softly: it is not the user's.
        cap(.press, Text(Image(systemName: "computermouse")), isSoft: scene.press == .virtual)
      }
      section("Commands") {
        ForEach(GestureEvent.Phase.allCases, id: \.self) { phase in
          cap(
            .command(phase), Text("\(Image(systemName: "terminal")) \(phase.displayName)"),
            isWord: true)
        }
      }
    }
    // Its own size, whatever room it is offered: a cap never wraps.
    .fixedSize()
    .coordinateSpace(.named(GestureKeysPart.space))
    // A picture of what the rows of the form say in words.
    .accessibilityHidden(true)
  }

  private func section(_ title: String, @ViewBuilder caps: () -> some View) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.subheadline).foregroundStyle(.secondary)
        .reportingFrame(of: .title(title))
      HStack(spacing: 3) { caps() }
    }
  }

  /// The label decides the cap's size (at least square), the shape is
  /// behind it and the text over it, unlit and lit, crossfading.
  private func cap(
    _ cap: GestureCap, _ label: Text, isWord: Bool = false, isSoft: Bool = false
  ) -> some View {
    let isUsed = scene.uses(cap)
    let lit = scene.lit(cap)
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
      .reportingFrame(of: .cap(cap))
  }

  /// A cap's least width and its height.
  private static let side: CGFloat = 24
}

/// A title or cap of `GestureKeys`, whose frame it reports in its own
/// coordinate space: where the keys of a demo being played are masked.
enum GestureKeysPart: Hashable {
  case title(String)
  case cap(GestureCap)

  static let space = "GestureKeys"

  struct Frames: SwiftUI.PreferenceKey {
    static let defaultValue: [GestureKeysPart: CGRect] = [:]
    static func reduce(
      value: inout [GestureKeysPart: CGRect], nextValue: () -> [GestureKeysPart: CGRect]
    ) {
      value.merge(nextValue()) { $1 }
    }
  }
}

extension View {
  fileprivate func reportingFrame(of part: GestureKeysPart) -> some View {
    background {
      GeometryReader { proxy in
        Color.clear.preference(
          key: GestureKeysPart.Frames.self,
          value: [part: proxy.frame(in: .named(GestureKeysPart.space))])
      }
    }
  }
}
