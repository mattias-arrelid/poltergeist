import AppKit

/// A window's settings, as System Settings sets them out: sections of rows
/// in boxes, scrolling when there are more than fit.
///
///     Form {
///       Section("Text") {
///         Row("Font", control: Popup(…))
///         Row("Chain key", description: "…", control: recorder)
///           .visible { settings.chainClicks == .onKey }
///         Rows(warnings: { settings.keysWarnings }, text: …, fix: …, button: …)
///       }
///     }
final class Form: NSView {
  /// Round the sections, and between two of them.
  private static let margin: CGFloat = 20
  private static let spacing: CGFloat = 10
  /// What scrolls, where the form does.
  private var document: NSView?
  private var focus: NSKeyValueObservation?

  /// - Parameter scrolls: false for a form as high as its sections, where
  ///   something else takes the room that is left.
  convenience init(scrolls: Bool = true, @ViewsBuilder _ sections: () -> [NSView]) {
    self.init(frame: .zero)
    let sections = sections()
    let stack = VStack(spacing: Self.spacing) { sections }
    // A title, like a footer, stands off from the section before it.
    for (section, next) in zip(sections, sections.dropFirst()) {
      let apart = [(section as? Section)?.hasFooter, (next as? Section)?.hasHeader]
      stack.setCustomSpacing(
        Self.spacing + Self.margin * CGFloat(apart.count(where: { $0 == true })), after: section)
    }

    let margins = NSEdgeInsets(horizontal: Self.margin, vertical: Self.margin)
    guard scrolls else {
      addSubview(stack)
      stack.pin(to: self, insets: margins)
      return
    }
    let document = Flipped()
    document.addSubview(stack)
    stack.pin(to: document, insets: margins)

    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = document
    document.translatesAutoresizingMaskIntoConstraints = false
    NSLayoutConstraint.activate([
      document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
      document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
      document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
    ])
    addSubview(scroll)
    scroll.pin(to: self)
    self.document = document
  }

  /// The control the keyboard moves to (Tab) is scrolled to, with its row:
  /// a window does not see to that itself.
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    focus = nil
    guard document != nil, let window else { return }
    focus = window.observe(\.firstResponder) { [weak self] _, _ in
      Task { @MainActor in self?.showFocus() }
    }
  }

  private func showFocus() {
    guard let document, var view = window?.firstResponder as? NSView else { return }
    // A text field is typed in through the window's editor.
    if let editor = view as? NSTextView, editor.isFieldEditor,
      let field = editor.delegate as? NSView
    {
      view = field
    }
    guard view.isDescendant(of: document) else { return }
    var shown: NSView = view
    while let parent = shown.superview, !(shown is Row), parent !== document { shown = parent }
    let target = shown is Row ? shown : view
    target.scrollToVisible(target.bounds.insetBy(dx: 0, dy: -Self.spacing))
  }

  /// Its content starts at the top.
  private final class Flipped: NSView {
    override var isFlipped: Bool { true }
  }
}

/// Rows that belong together, in a box: under a title, which may have a
/// button beside it, and over a footer.
final class Section: NSView {
  /// How far the title, the footer and the rows' content stand in from the
  /// box's edge.
  static let inset: CGFloat = 10

  private let rows = NSStackView()
  private(set) var hasHeader = false
  private(set) var hasFooter = false

  /// - Parameter isFooterSelectable: for a footer with a name in it that
  ///   is copied.
  convenience init(
    _ title: String? = nil, accessory: NSView? = nil, footer: String? = nil,
    isFooterSelectable: Bool = false, @ViewsBuilder rows content: () -> [NSView]
  ) {
    self.init(
      header: title.map { Label($0, style: .headline) }, accessory: accessory, footer: footer,
      isFooterSelectable: isFooterSelectable, rows: content)
  }

  /// A section whose title follows the model.
  convenience init(
    title: @escaping @MainActor () -> String, footer: String? = nil,
    @ViewsBuilder rows content: () -> [NSView]
  ) {
    self.init(
      header: Label(style: .headline, text: title), accessory: nil, footer: footer,
      isFooterSelectable: false, rows: content)
  }

  private convenience init(
    header: NSView?, accessory: NSView?, footer: String?, isFooterSelectable: Bool,
    @ViewsBuilder rows content: () -> [NSView]
  ) {
    self.init(frame: .zero)
    hasHeader = header != nil
    hasFooter = footer != nil
    rows.orientation = .vertical
    rows.spacing = 0
    rows.alignment = .leading
    for row in content() { add(row) }
    let inset = NSEdgeInsets(horizontal: Self.inset)
    let stack = VStack(spacing: 10) {
      if let header {
        // A button beside the title stands a little further off the box.
        HStack(
          insets: accessory == nil
            ? inset : .init(top: 3, left: inset.left, bottom: 5, right: inset.right)
        ) {
          header
          if let accessory { accessory }
        }
      }
      GroupBox(rows)
      if let footer {
        HStack(insets: inset) {
          Label(
            footer, style: .description, colour: .secondaryLabelColor,
            isSelectable: isFooterSelectable)
        }
      }
    }
    addSubview(stack)
    stack.pin(to: self)
    for case let placeholder as Rows in rows.arrangedSubviews { placeholder.place() }
    updateSeparators()
  }

  /// Puts a row at the end, or where `index` says.
  fileprivate func add(_ row: NSView, at index: Int? = nil) {
    rows.insertArrangedSubview(row, at: index ?? rows.arrangedSubviews.count)
    row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
  }

  fileprivate func index(of row: NSView) -> Int? { rows.arrangedSubviews.firstIndex(of: row) }

  /// A line over every row but the first that shows. Called when a row
  /// comes or goes.
  func updateSeparators() {
    var isFirst = true
    for case let row as Row in rows.arrangedSubviews where !row.isHidden {
      row.separator.isHidden = isFirst
      isFirst = false
    }
  }
}

/// One row of a section: a title, perhaps a description under it, and the
/// control it is about at the right, centred against both; or content of
/// the row's own.
final class Row: NSView {
  fileprivate let separator = Divider()
  /// A row with a description gets more room than a plain one, as its two
  /// lines sit closer than two rows.
  static let padding: CGFloat = 10
  static let describedPadding: CGFloat = 14
  private static let minimumHeight: CGFloat = 38

  /// A row of content of its own, from edge to edge.
  convenience init(_ content: NSView, padding: CGFloat = Row.padding) {
    self.init(frame: .zero)
    addSubview(content)
    addSubview(separator)
    content.translatesAutoresizingMaskIntoConstraints = false
    separator.translatesAutoresizingMaskIntoConstraints = false
    let compact = content.topAnchor.constraint(equalTo: topAnchor, constant: padding)
    compact.priority = .defaultHigh
    NSLayoutConstraint.activate([
      content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Section.inset),
      trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: Section.inset),
      content.centerYAnchor.constraint(equalTo: centerYAnchor),
      content.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: padding),
      compact,
      heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumHeight),
      separator.topAnchor.constraint(equalTo: topAnchor),
      separator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Section.inset),
      trailingAnchor.constraint(equalTo: separator.trailingAnchor, constant: Section.inset),
    ])
  }

  /// A title, and what it sets at the right.
  convenience init(_ title: String, description: String? = nil, control: NSView? = nil) {
    self.init(
      HStack(spacing: 16) {
        Row.title(title, description.map(Row.description))
        if let control { control }
      }, padding: description == nil ? Row.padding : Row.describedPadding)
  }

  /// A title whose description follows the model, and what it sets.
  convenience init(
    _ title: String, description: @escaping @MainActor () -> String, control: NSView
  ) {
    self.init(
      HStack(spacing: 16) {
        Row.title(
          title, Label(style: .description, colour: .secondaryLabelColor, text: description))
        control
      }, padding: Row.describedPadding)
  }

  /// A control too wide to sit beside its title: under it, at the left.
  convenience init(_ title: String, description: String, under control: NSView) {
    let title = Row.title(title, Row.description(description))
    let stack = VStack(spacing: 10, alignment: .leading) {
      title
      control
    }
    self.init(stack, padding: Row.describedPadding)
    // As wide as the row where it gives way (a field, a drawing); at its
    // own width where it does not (segments, buttons).
    let fill = control.widthAnchor.constraint(equalTo: stack.widthAnchor)
    fill.priority = .init(NSLayoutConstraint.Priority.defaultLow.rawValue + 1)
    NSLayoutConstraint.activate([
      title.widthAnchor.constraint(equalTo: stack.widthAnchor),
      control.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
      fill,
    ])
  }

  private static func description(_ text: String) -> Label {
    Label(text, style: .description, colour: .secondaryLabelColor)
  }

  private static func title(_ title: String, _ description: Label?) -> NSView {
    let stack = VStack(spacing: 2) {
      Label(title)
      if let description { description }
    }
    // The title takes the room the control leaves.
    stack.setContentHuggingPriority(.init(1), for: .horizontal)
    stack.setHuggingPriority(.init(1), for: .horizontal)
    stack.setHuggingPriority(.required, for: .vertical)
    return stack
  }
}

/// Rows that come and go with the model: one for each item, in this place
/// in the section, made again only when the items are other ones.
final class Rows: NSView {
  private var current: [Row] = []

  convenience init<Item: Equatable>(
    _ items: @escaping @MainActor () -> [Item], row: @escaping @MainActor (Item) -> Row
  ) {
    self.init(frame: .zero)
    isHidden = true
    var shown: [Item]?
    observe { view in
      let items = items()
      guard items != shown else { return }
      shown = items
      for row in view.current { row.removeFromSuperview() }
      view.current = items.map(row)
      view.place()
    }
  }

  override func viewDidMoveToSuperview() {
    super.viewDidMoveToSuperview()
    place()
  }

  /// Puts the rows after this view, which holds their place.
  fileprivate func place() {
    guard let section = enclosingSection, let index = section.index(of: self) else { return }
    for (offset, row) in current.enumerated() where row.superview == nil {
      section.add(row, at: index + 1 + offset)
    }
    section.updateSeparators()
  }
}
