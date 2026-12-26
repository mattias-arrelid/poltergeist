import AppKit

/// The sizes text comes in, the system's own: nothing smaller than a
/// description.
@MainActor
enum TextStyle {
  case body
  /// A section's title.
  case headline
  /// What a row or a window says about itself, under its title.
  case description
  /// What is typed, or was written by a program.
  case monospaced
  case monospacedDescription
  /// Numbers that change in place.
  case digits

  var font: NSFont {
    switch self {
    case .body: .preferredFont(forTextStyle: .body)
    case .headline: .preferredFont(forTextStyle: .headline)
    case .description: .preferredFont(forTextStyle: .subheadline)
    case .monospaced: .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    case .monospacedDescription:
      .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
    case .digits: .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    }
  }
}

/// Text that is read, not edited, on as many lines as it needs.
final class Label: NSTextField {
  convenience init(
    _ text: String, style: TextStyle = .body, colour: NSColor = .labelColor,
    alignment: NSTextAlignment = .natural, isSelectable: Bool = false
  ) {
    self.init(frame: .zero)
    stringValue = text
    self.isSelectable = isSelectable
    font = style.font
    textColor = colour
    self.alignment = alignment
  }

  override init(frame: NSRect) {
    super.init(frame: frame)
    isEditable = false
    isSelectable = false
    isBezeled = false
    drawsBackground = false
    font = TextStyle.body.font
    lineBreakMode = .byWordWrapping
    maximumNumberOfLines = 0
    cell?.wraps = true
    cell?.isScrollable = false
    // Wraps before it widens what it is in.
    setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    setContentCompressionResistancePriority(.required, for: .vertical)
    setContentHuggingPriority(.required, for: .vertical)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  /// Text that follows the model.
  convenience init(
    style: TextStyle = .body, colour: NSColor = .labelColor,
    alignment: NSTextAlignment = .natural, text: @escaping @MainActor () -> String
  ) {
    self.init("", style: style, colour: colour, alignment: alignment)
    observe { label in
      let text = text()
      if label.stringValue != text { label.stringValue = text }
    }
  }

  /// As wide as the text on one line, and as high as it is at the width
  /// the label is given: a text field of its own is measured on one line,
  /// or at a width it had before. Where the width is known before the
  /// label is laid out (a table's row, measured first), it is said with
  /// `preferredMaxLayoutWidth`.
  override var intrinsicContentSize: NSSize {
    guard let cell else { return super.intrinsicContentSize }
    let unbounded = CGFloat.greatestFiniteMagnitude
    let natural = cell.cellSize(
      forBounds: NSRect(x: 0, y: 0, width: unbounded, height: unbounded))
    let width = preferredMaxLayoutWidth > 0 ? preferredMaxLayoutWidth : frame.width
    guard width > 0, width < natural.width else { return natural }
    let wrapped = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: unbounded))
    return NSSize(width: natural.width, height: wrapped.height)
  }

  override func setFrameSize(_ newSize: NSSize) {
    let width = frame.width
    super.setFrameSize(newSize)
    if newSize.width != width { invalidateIntrinsicContentSize() }
  }
}

/// A symbol and the text it goes with, in one colour; the text's further
/// lines stay clear of the symbol.
final class SymbolLabel: NSStackView {
  private let image = NSImageView()
  private let label = Label(frame: .zero)

  convenience init(_ text: String, symbol: String, colour: NSColor = .labelColor) {
    self.init(frame: .zero)
    show(text, symbol: symbol, colour: colour)
  }

  override init(frame: NSRect) {
    super.init(frame: frame)
    orientation = .horizontal
    // An image view has no baseline; a symbol is as high as a line.
    alignment = .top
    spacing = 6
    image.symbolConfiguration = .init(textStyle: .body)
    image.fixedWidth()
    addArrangedSubview(image)
    addArrangedSubview(label)
    setHuggingPriority(.defaultHigh, for: .vertical)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  func show(_ text: String, symbol: String, colour: NSColor) {
    if label.stringValue != text { label.stringValue = text }
    image.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    image.contentTintColor = colour
    label.textColor = colour
  }
}

/// A push button that runs a closure. It may have more to offer when held
/// (`held`): a menu, which the other mouse button and VoiceOver also show.
final class Button: NSButton {
  private var run: @MainActor () -> Void = {}
  private var held: [@MainActor () -> Void] = []
  /// How long the button is held before its menu shows.
  private static let hold: TimeInterval = 0.4

  convenience init(_ title: String, action: @escaping @MainActor () -> Void) {
    self.init(frame: .zero)
    self.title = title
    bezelStyle = .push
    setButtonType(.momentaryPushIn)
    run = action
    target = self
    self.action = #selector(pressed)
    fixedWidth()
  }

  /// A button that is only its symbol, named for VoiceOver and the tooltip.
  convenience init(symbol: String, named name: String, action: @escaping @MainActor () -> Void) {
    self.init(name, action: action)
    image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)
    imagePosition = .imageOnly
    isBordered = false
    contentTintColor = .secondaryLabelColor
    toolTip = name
  }

  /// A button that, held, shows a menu of what else it can do.
  convenience init(
    _ title: String, held: [(title: String, action: @MainActor () -> Void)],
    action: @escaping @MainActor () -> Void
  ) {
    self.init(title, action: action)
    self.held = held.map(\.action)
    let menu = NSMenu()
    for (index, item) in held.enumerated() {
      let item = NSMenuItem(title: item.title, action: #selector(chosen), keyEquivalent: "")
      item.target = self
      item.tag = index
      menu.addItem(item)
    }
    self.menu = menu
  }

  @objc private func pressed() { run() }

  @objc private func chosen(_ item: NSMenuItem) {
    if held.indices.contains(item.tag) { held[item.tag]() }
  }

  /// Let go in time, it is a click; held, the menu shows under the button
  /// and the click is not made.
  override func mouseDown(with event: NSEvent) {
    guard let menu, !held.isEmpty, isEnabled else { return super.mouseDown(with: event) }
    highlight(true)
    let released = window?.nextEvent(
      matching: .leftMouseUp, until: Date(timeIntervalSinceNow: Self.hold), inMode: .eventTracking,
      dequeue: true)
    highlight(false)
    if let released {
      if bounds.contains(convert(released.locationInWindow, from: nil)) { run() }
    } else {
      menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY + 4), in: self)
    }
  }
}

/// A button with more to offer: a click does the first of its actions, the
/// arrow beside it shows them all.
final class MenuButton: NSComboButton {
  private var actions: [@MainActor () -> Void] = []

  convenience init(_ title: String, actions: [(title: String, action: @MainActor () -> Void)]) {
    self.init(frame: .zero)
    self.title = title
    style = .split
    self.actions = actions.map(\.action)
    let menu = NSMenu()
    for (index, item) in actions.enumerated() {
      let item = NSMenuItem(title: item.title, action: #selector(chosen), keyEquivalent: "")
      item.target = self
      item.tag = index
      menu.addItem(item)
    }
    self.menu = menu
    target = self
    action = #selector(pressed)
    fixedWidth()
  }

  @objc private func pressed() { actions.first?() }

  @objc private func chosen(_ item: NSMenuItem) {
    if actions.indices.contains(item.tag) { actions[item.tag]() }
  }
}

/// A switch; its title is what VoiceOver reads.
final class Switch: NSSwitch {
  private var bound: Bound<Bool>?

  convenience init(_ title: String, _ bound: Bound<Bool>) {
    self.init(frame: .zero)
    self.bound = bound
    setAccessibilityLabel(title)
    // The size a row of System Settings has its switch at.
    controlSize = .mini
    target = self
    action = #selector(changed)
    fixedWidth()
    observe { view in
      let state: NSControl.StateValue = bound.get() ? .on : .off
      if view.state != state { view.state = state }
    }
  }

  @objc private func changed() { bound?.set(state == .on) }
}

/// A checkbox with its title beside it: for a setting among others in a
/// line, or a row of a list.
final class Checkbox: NSButton {
  private var bound: Bound<Bool>?

  convenience init(_ title: String, _ bound: Bound<Bool>) {
    self.init(frame: .zero)
    self.bound = bound
    setButtonType(.switch)
    self.title = title
    target = self
    action = #selector(changed)
    fixedWidth()
    observe { view in
      let state: NSControl.StateValue = bound.get() ? .on : .off
      if view.state != state { view.state = state }
    }
  }

  @objc private func changed() { bound?.set(state == .on) }
}

/// A button that stays in while what it stands for is on: one of a few
/// that may all be on.
final class ToggleButton: NSButton {
  private var bound: Bound<Bool>?

  /// - Parameter name: what VoiceOver and the tooltip say, where the title
  ///   is a sign.
  convenience init(_ title: String, named name: String, _ bound: Bound<Bool>) {
    self.init(frame: .zero)
    self.bound = bound
    setButtonType(.pushOnPushOff)
    bezelStyle = .push
    self.title = title
    toolTip = name
    setAccessibilityLabel(name)
    target = self
    action = #selector(changed)
    fixedWidth()
    observe { view in
      let state: NSControl.StateValue = bound.get() ? .on : .off
      if view.state != state { view.state = state }
    }
  }

  @objc private func changed() { bound?.set(state == .on) }
}

extension NSControl {
  /// To be used while `condition` holds; dimmed otherwise.
  @discardableResult
  func enabled(_ condition: @escaping @MainActor () -> Bool) -> Self {
    observe { control in
      let isEnabled = condition()
      if control.isEnabled != isEnabled { control.isEnabled = isEnabled }
    }
  }
}

/// One of several, by its stored name: what a pop-up menu and a row of
/// segments choose between.
struct Option {
  let value: String
  let title: String

  init(_ value: String, _ title: String) {
    self.value = value
    self.title = title
  }
}

/// A pop-up menu of options, in groups with a line between them.
final class Popup: NSPopUpButton {
  private var bound: Bound<String>?

  convenience init(_ title: String, _ bound: Bound<String>, groups: [[Option]]) {
    self.init(frame: .zero, pullsDown: false)
    self.bound = bound
    setAccessibilityLabel(title)
    for (index, group) in groups.enumerated() {
      if index > 0 { menu?.addItem(.separator()) }
      for option in group {
        let item = NSMenuItem(title: option.title, action: nil, keyEquivalent: "")
        item.representedObject = option.value
        menu?.addItem(item)
      }
    }
    isBordered = false
    target = self
    action = #selector(changed)
    fixedWidth()
    observe { view in
      let index = view.indexOfItem(withRepresentedObject: bound.get())
      if view.indexOfSelectedItem != index { view.selectItem(at: index) }
    }
  }

  convenience init(_ title: String, _ bound: Bound<String>, options: [Option]) {
    self.init(title, bound, groups: [options])
  }

  @objc private func changed() {
    if let value = selectedItem?.representedObject as? String { bound?.set(value) }
  }
}

/// A row of segments, one chosen.
final class Segments: NSSegmentedControl {
  private var bound: Bound<String>?
  private var values: [String] = []

  convenience init(_ title: String, _ bound: Bound<String>, options: [Option]) {
    self.init(frame: .zero)
    self.bound = bound
    values = options.map(\.value)
    setAccessibilityLabel(title)
    segmentCount = options.count
    trackingMode = .selectOne
    for (index, option) in options.enumerated() { setLabel(option.title, forSegment: index) }
    target = self
    action = #selector(changed)
    fixedWidth()
    observe { view in
      let index = view.values.firstIndex(of: bound.get()) ?? -1
      if view.selectedSegment != index { view.selectedSegment = index }
    }
  }

  @objc private func changed() {
    if values.indices.contains(selectedSegment) { bound?.set(values[selectedSegment]) }
  }
}

/// A slider that stops at every step.
final class Slider: NSSlider {
  private var bound: Bound<Double>?

  convenience init(
    _ title: String, _ bound: Bound<Double>, in range: ClosedRange<Double>, step: Double
  ) {
    self.init(frame: .zero)
    self.bound = bound
    setAccessibilityLabel(title)
    minValue = range.lowerBound
    maxValue = range.upperBound
    numberOfTickMarks = Int(((range.upperBound - range.lowerBound) / step).rounded()) + 1
    allowsTickMarkValuesOnly = true
    isContinuous = true
    target = self
    action = #selector(changed)
    observe { view in
      let value = bound.get()
      if view.doubleValue != value { view.doubleValue = value }
    }
  }

  @objc private func changed() { bound?.set(doubleValue) }
}

/// A text field for what is typed as it is stored, in the typewriter face.
/// Bordered, so that its prompt does not read as text.
///
/// What is wrong with the text can be shown in it: `marked` gives the
/// characters to colour as a warning, as they are typed, and `tidied` the
/// text to keep once the typing is done (Return, Tab, a click elsewhere).
final class Field: NSTextField, NSTextFieldDelegate {
  private var bound: Bound<String>?
  private var marked: (@MainActor (String) -> [String.Index])?
  private var tidied: (@MainActor (String) -> String)?

  convenience init(
    _ title: String, _ bound: Bound<String>, prompt: String,
    alignment: NSTextAlignment = .natural, wraps: Bool = false,
    marked: (@MainActor (String) -> [String.Index])? = nil,
    tidied: (@MainActor (String) -> String)? = nil
  ) {
    self.init(frame: .zero)
    self.bound = bound
    self.marked = marked
    self.tidied = tidied
    setAccessibilityLabel(title)
    placeholderString = prompt
    font = TextStyle.monospaced.font
    self.alignment = alignment
    isBezeled = true
    bezelStyle = .roundedBezel
    if wraps {
      // A rounded bezel is one line high; a field that wraps has the square one.
      bezelStyle = .squareBezel
      lineBreakMode = .byCharWrapping
      maximumNumberOfLines = 0
      cell?.wraps = true
      cell?.isScrollable = false
    } else {
      // One line, however long: it scrolls as it is typed in.
      cell?.usesSingleLineMode = true
      cell?.isScrollable = true
      lineBreakMode = .byClipping
    }
    delegate = self
    observe { view in
      let text = bound.get()
      // Not while it says the same: setting it would move the insertion point.
      if view.stringValue != text { view.stringValue = text }
      view.mark()
    }
  }

  func controlTextDidChange(_ notification: Notification) {
    bound?.set(stringValue)
    mark()
  }

  /// The editor starts from the plain text: what was marked is marked again.
  override func becomeFirstResponder() -> Bool {
    let became = super.becomeFirstResponder()
    if became { mark() }
    return became
  }

  func controlTextDidEndEditing(_ notification: Notification) {
    guard let tidied else { return }
    let tidy = tidied(stringValue)
    if tidy != stringValue { bound?.set(tidy) }
  }

  /// Colours what `marked` gives, and nothing else: in the field's editor
  /// while it is typed in, in the field itself otherwise.
  private func mark() {
    guard let marked else { return }
    let text = stringValue
    let ranges = marked(text).map { NSRange($0...$0, in: text) }
    let whole = NSRange(location: 0, length: (text as NSString).length)
    if let storage = (currentEditor() as? NSTextView)?.textStorage, storage.length == whole.length {
      storage.beginEditing()
      storage.addAttribute(.foregroundColor, value: NSColor.textColor, range: whole)
      for range in ranges {
        storage.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: range)
      }
      storage.endEditing()
    } else if currentEditor() == nil {
      let paragraph = NSMutableParagraphStyle()
      paragraph.alignment = alignment
      paragraph.lineBreakMode = lineBreakMode
      let shown = NSMutableAttributedString(
        string: text,
        attributes: [
          .font: font ?? TextStyle.monospaced.font, .foregroundColor: NSColor.textColor,
          .paragraphStyle: paragraph,
        ])
      for range in ranges {
        shown.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: range)
      }
      if attributedStringValue != shown { attributedStringValue = shown }
    }
  }
}

/// A colour, chosen in the system's colour panel.
final class ColourWell: NSColorWell {
  private var bound: Bound<NSColor>?

  convenience init(_ title: String, _ bound: Bound<NSColor>) {
    self.init(frame: .zero)
    self.bound = bound
    setAccessibilityLabel(title)
    target = self
    action = #selector(changed)
    height(24)
    observe { view in
      let colour = bound.get()
      if view.color != colour { view.color = colour }
    }
  }

  @objc private func changed() { bound?.set(color) }
}
