import AppKit

/// Collects the views written in a block: one after another, under `if`
/// and in `for`.
@MainActor
@resultBuilder
enum ViewsBuilder {
  static func buildExpression(_ view: NSView) -> [NSView] { [view] }
  static func buildExpression(_ views: [NSView]) -> [NSView] { views }
  static func buildBlock(_ parts: [NSView]...) -> [NSView] { parts.flatMap { $0 } }
  static func buildOptional(_ part: [NSView]?) -> [NSView] { part ?? [] }
  static func buildEither(first part: [NSView]) -> [NSView] { part }
  static func buildEither(second part: [NSView]) -> [NSView] { part }
  static func buildArray(_ parts: [[NSView]]) -> [NSView] { parts.flatMap { $0 } }
}

/// Views side by side. The first view that gives way (`Spacer`, or a row's
/// title) takes the room left over.
class HStack: NSStackView {
  convenience init(
    spacing: CGFloat = 8, alignment: NSLayoutConstraint.Attribute = .centerY,
    distribution: NSStackView.Distribution = .fill, insets: NSEdgeInsets = NSEdgeInsetsZero,
    @ViewsBuilder _ views: () -> [NSView]
  ) {
    self.init(frame: .zero)
    orientation = .horizontal
    self.distribution = distribution
    self.spacing = spacing
    self.alignment = alignment
    edgeInsets = insets
    // No taller than what it holds, where nothing else decides.
    setHuggingPriority(.defaultHigh, for: .vertical)
    for view in views() { addArrangedSubview(view) }
  }
}

/// Views under one another, each as wide as the stack unless `alignment`
/// says where it sits.
class VStack: NSStackView {
  convenience init(
    spacing: CGFloat = 8, alignment: NSLayoutConstraint.Attribute? = nil,
    insets: NSEdgeInsets = NSEdgeInsetsZero, @ViewsBuilder _ views: () -> [NSView]
  ) {
    self.init(frame: .zero)
    orientation = .vertical
    self.spacing = spacing
    self.alignment = alignment ?? .leading
    edgeInsets = insets
    for view in views() {
      addArrangedSubview(view)
      if alignment == nil {
        view.widthAnchor.constraint(
          equalTo: widthAnchor, constant: -(insets.left + insets.right)
        ).isActive = true
      }
    }
  }
}

/// Room that gives way before anything else does.
final class Spacer: NSView {
  override init(frame: NSRect) {
    super.init(frame: frame)
    for orientation in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
      setContentHuggingPriority(.init(1), for: orientation)
      setContentCompressionResistancePriority(.init(1), for: orientation)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }
}

/// A hairline between two parts of a window.
final class Divider: NSBox {
  override init(frame: NSRect) {
    super.init(frame: frame)
    boxType = .separator
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }
}

/// The system's box round content that belongs together.
final class GroupBox: NSBox {
  convenience init(_ content: NSView, insets: NSEdgeInsets = NSEdgeInsetsZero) {
    self.init(frame: .zero)
    boxType = .primary
    titlePosition = .noTitle
    contentViewMargins = .zero
    fill(with: content, insets: insets)
  }
}

extension NSBox {
  /// Makes `view` the box's content, the box as large as it needs.
  func fill(with view: NSView, insets: NSEdgeInsets = NSEdgeInsetsZero) {
    guard let contentView else { return }
    contentView.addSubview(view)
    view.pin(to: contentView, insets: insets)
  }
}

extension NSView {
  /// Holds the view's edges to `other`'s, inset.
  func pin(to other: NSView, insets: NSEdgeInsets = NSEdgeInsetsZero) {
    translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      topAnchor.constraint(equalTo: other.topAnchor, constant: insets.top),
      leadingAnchor.constraint(equalTo: other.leadingAnchor, constant: insets.left),
      other.trailingAnchor.constraint(equalTo: trailingAnchor, constant: insets.right),
      other.bottomAnchor.constraint(equalTo: bottomAnchor, constant: insets.bottom),
    ])
  }

  @discardableResult
  func width(_ width: CGFloat) -> Self {
    widthAnchor.constraint(equalToConstant: width).isActive = true
    return self
  }

  @discardableResult
  func height(_ height: CGFloat) -> Self {
    heightAnchor.constraint(equalToConstant: height).isActive = true
    return self
  }

  /// Keeps its own width, whatever room there is.
  @discardableResult
  func fixedWidth() -> Self {
    setContentHuggingPriority(.required, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .horizontal)
    return self
  }

  /// There while `condition` holds; out of the layout otherwise.
  @discardableResult
  func visible(_ condition: @escaping @MainActor () -> Bool) -> Self {
    observe { view in
      let isHidden = !condition()
      guard view.isHidden != isHidden else { return }
      view.isHidden = isHidden
      view.enclosingSection?.updateSeparators()
    }
  }

  var enclosingSection: Section? {
    var view = superview
    while let current = view {
      if let section = current as? Section { return section }
      view = current.superview
    }
    return nil
  }
}

extension NSEdgeInsets {
  init(horizontal: CGFloat = 0, vertical: CGFloat = 0) {
    self.init(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
  }
}
