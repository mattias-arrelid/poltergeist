import AppKit

/// A line of a log, as `LogView` shows it.
@MainActor
protocol LogLine {
  /// Rising: a later line has a higher one.
  var id: Int { get }
  var time: Date { get }
  var text: String { get }
  var colour: NSColor { get }
}

/// A log, as text that can be selected across lines: each line's time,
/// then what was written, its further lines under where it starts. Lines
/// added to the end and taken from the start are just that in the text;
/// nothing else is laid out again. Any other change (a filter, lines taken
/// out of the middle) sets the text anew.
final class LogView: NSScrollView {
  private let text = NSTextView()
  /// The lines shown, by id, and how long each is in the text.
  private var shown: [(id: Int, length: Int)] = []

  convenience init<Line: LogLine>(_ lines: @escaping @MainActor () -> [Line]) {
    self.init(frame: .zero)
    hasVerticalScroller = true
    drawsBackground = false
    text.isEditable = false
    text.drawsBackground = false
    // Its text under the window's margin, less the text container's own.
    text.textContainerInset = NSSize(width: 15, height: 6)
    text.autoresizingMask = [.width]
    text.isVerticallyResizable = true
    text.textContainer?.widthTracksTextView = true
    documentView = text
    observe { $0.show(lines()) }
  }

  private func show<Line: LogLine>(_ lines: [Line]) {
    guard let storage = text.textStorage else { return }
    storage.beginEditing()
    // Those no longer kept, from the start.
    let firstKept = lines.first?.id ?? .max
    let gone = shown.prefix { $0.id < firstKept }
    if !gone.isEmpty {
      storage.deleteCharacters(in: NSRange(location: 0, length: gone.reduce(0) { $0 + $1.length }))
      shown.removeFirst(gone.count)
    }
    // Not what is shown with more at its end: from the beginning.
    if shown.count > lines.count || !zip(shown, lines).allSatisfy({ $0.id == $1.id }) {
      storage.deleteCharacters(in: NSRange(location: 0, length: storage.length))
      shown = []
    }
    for line in lines.dropFirst(shown.count) {
      let entry = Self.entry(line)
      storage.append(entry)
      shown.append((line.id, entry.length))
    }
    storage.endEditing()
    text.scrollToEndOfDocument(nil)
  }

  private static let font = TextStyle.monospacedDescription.font
  private static let timeFormat = Date.FormatStyle().hour().minute().second()
    .secondFraction(.fractional(3))
  private static let gap = "  "

  /// A line of the entry: its first starts at the left, with the time, and
  /// every other where the first one's text does, wrapped or written so.
  private static func paragraph(isFirst: Bool, indent: CGFloat) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.firstLineHeadIndent = isFirst ? 0 : indent
    style.headIndent = indent
    return style
  }

  private static func entry<Line: LogLine>(_ line: Line) -> NSAttributedString {
    let time = line.time.formatted(timeFormat) + gap
    let indent = (time as NSString).size(withAttributes: [.font: font]).width
    let first = paragraph(isFirst: true, indent: indent)
    let entry = NSMutableAttributedString(
      string: time,
      attributes: [
        .font: font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: first,
      ])
    for (index, part) in line.text.split(separator: "\n", omittingEmptySubsequences: false)
      .enumerated()
    {
      entry.append(
        NSAttributedString(
          string: part + "\n",
          attributes: [
            .font: font, .foregroundColor: line.colour,
            .paragraphStyle: index == 0 ? first : paragraph(isFirst: false, indent: indent),
          ]))
    }
    return entry
  }
}
