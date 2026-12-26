import AppKit
import PoltergeistCore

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

  /// What is drawn: without motion (Reduce Motion, rendering into files) a
  /// demo shows its still.
  @MainActor var shown: GestureDiagramContent {
    if case .demo(let demo, _) = self,
      Self.isFrozen || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    {
      return .scene(demo.scene(at: GestureDemo.stillTime))
    }
    return self
  }
}

/// A picture of a gesture, in two parts: `GestureKeysView`, what the hands
/// do and what runs (the five keys, the press, the begin and end commands),
/// and the windows (`GestureScene.marks`): the window, the pointer, and for
/// a resize the corner that follows the pointer (filled dot) and the point
/// that stays put (ring). The one drawing of a gesture: Settings shows the
/// selected gesture's demo, the inspector the gesture in progress, or else
/// the last one's demo (`InspectorState.diagram`).
///
/// Both parts are layers, and play the content by themselves, on the same
/// clock, so they stay in step wherever they are: a demo is played by Core
/// Animation (`GestureLayers.swift` says why), and nothing here does
/// anything while it plays. The legend (`content.legend`) is the drawing's
/// tooltip.
final class GestureDiagram: NSView {
  enum Arrangement {
    /// The keys above the windows, as the inspector has them.
    case stacked
    /// Side by side where there is room, the windows at the right; else
    /// the windows under the keys.
    case besideWhereItFits
  }

  private let keys = GestureKeysView()
  private let windows = GestureSceneLayerView()
  private let arrangement: Arrangement
  private let scale: CGFloat
  private var content = GestureDiagramContent.scene(.idle)

  /// - Parameters:
  ///   - scale: of the windows only, the one fixed size in the app's
  ///     windows: the keys' text stays at a size that can be read.
  ///   - content: what to show; followed.
  init(
    _ arrangement: Arrangement = .stacked, scale: CGFloat = 1,
    content: @escaping @MainActor () -> GestureDiagramContent
  ) {
    self.arrangement = arrangement
    self.scale = scale
    super.init(frame: .zero)
    addSubview(keys)
    addSubview(windows)
    // A picture of what the words around it say.
    setAccessibilityElement(false)
    setContentHuggingPriority(.init(1), for: .horizontal)
    setContentHuggingPriority(.required, for: .vertical)
    setContentCompressionResistancePriority(.required, for: .vertical)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(motionChanged),
      name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    observe { $0.show(content()) }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override var isFlipped: Bool { true }

  private func show(_ content: GestureDiagramContent) {
    self.content = content
    let shown = content.shown
    keys.show(shown)
    windows.show(shown, scale: scale)
    let legend = content.legend
    if toolTip != legend { toolTip = legend }
  }

  @objc private func motionChanged() { show(content) }

  private var windowsSize: CGSize {
    CGSize(width: GestureScene.size.width * scale, height: GestureScene.size.height * scale)
  }

  /// Between the keys and the windows: side by side, and one under the other.
  private static let besideSpacing: CGFloat = 16
  private static let underSpacing: CGFloat = 12
  private static let stackedSpacing: CGFloat = 6

  private func isBeside(at width: CGFloat) -> Bool {
    arrangement == .besideWhereItFits
      && width >= keys.size.width + Self.besideSpacing + windowsSize.width
  }

  override var intrinsicContentSize: NSSize {
    let keys = keys.size
    let windows = windowsSize
    let width = max(keys.width, windows.width)
    if isBeside(at: frame.width) {
      return NSSize(width: width, height: max(keys.height, windows.height))
    }
    let spacing = arrangement == .stacked ? Self.stackedSpacing : Self.underSpacing
    return NSSize(width: width, height: keys.height + spacing + windows.height)
  }

  override func setFrameSize(_ newSize: NSSize) {
    let wasBeside = isBeside(at: frame.width)
    super.setFrameSize(newSize)
    if isBeside(at: newSize.width) != wasBeside { invalidateIntrinsicContentSize() }
  }

  override func layout() {
    super.layout()
    let keysSize = keys.size
    let windowsSize = windowsSize
    if isBeside(at: bounds.width) {
      keys.frame = CGRect(
        origin: CGPoint(x: 0, y: ((bounds.height - keysSize.height) / 2).rounded()),
        size: keysSize)
      windows.frame = CGRect(
        origin: CGPoint(
          x: bounds.width - windowsSize.width,
          y: ((bounds.height - windowsSize.height) / 2).rounded()), size: windowsSize)
    } else {
      let spacing = arrangement == .stacked ? Self.stackedSpacing : Self.underSpacing
      keys.frame = CGRect(origin: .zero, size: keysSize)
      windows.frame = CGRect(
        origin: CGPoint(x: 0, y: keysSize.height + spacing), size: windowsSize)
    }
  }
}
