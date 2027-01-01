import AppKit

extension Rows {
  /// A section's warnings: all in one row, each with the button that settles
  /// it where there is one; no row while there are none. They go after the
  /// rows being used, so that none of those moves.
  ///
  /// - Parameters:
  ///   - text: what a warning says.
  ///   - fix: what settles it, if anything can. Where one settles several,
  ///     its button is there once.
  ///   - button: the button for a fix.
  convenience init<Warning: Equatable, Fix: Equatable>(
    warnings: @escaping @MainActor () -> [Warning],
    text: @escaping @MainActor (Warning) -> String,
    fix: @escaping @MainActor (Warning) -> Fix?,
    button: @escaping @MainActor (Fix) -> Button
  ) {
    let all: @MainActor () -> [[Warning]] = {
      let warnings = warnings()
      return warnings.isEmpty ? [] : [warnings]
    }
    self.init(all) { warnings in
      var fixes: [Fix?] = []
      for fix in warnings.map(fix) { fixes.append(fixes.contains(fix) ? nil : fix) }
      return Row(
        VStack(spacing: 10) {
          for (warning, fix) in zip(warnings, fixes) {
            HStack(spacing: 16) {
              WarningText(text(warning))
              if let fix { button(fix) }
            }
          }
        })
    }
  }
}

/// A warning sign and what it is about. The sign alone is coloured, so that
/// several read as one list.
private final class WarningText: NSView {
  convenience init(_ text: String) {
    self.init(frame: .zero)
    let sign = NSImageView()
    sign.image = NSImage(
      systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Warning")
    sign.symbolConfiguration = .init(textStyle: .body)
    sign.contentTintColor = .systemOrange
    // The text takes what room is over, not the sign.
    sign.fixedWidth()
    let text = Label(text)
    for view in [sign, text] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    let capitals = NSFont.preferredFont(forTextStyle: .body).capHeight
    NSLayoutConstraint.activate([
      sign.leadingAnchor.constraint(equalTo: leadingAnchor),
      // Centred on the first line's capitals, however many lines follow.
      sign.centerYAnchor.constraint(equalTo: text.firstBaselineAnchor, constant: -capitals / 2),
      text.leadingAnchor.constraint(equalTo: sign.trailingAnchor, constant: 6),
      text.trailingAnchor.constraint(equalTo: trailingAnchor),
      text.topAnchor.constraint(equalTo: topAnchor),
      text.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
  }
}
