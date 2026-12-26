import AppKit
import PoltergeistCore

/// A short message at the top of the screen the pointer is on, gone by
/// itself. For what the user must be told while another application is in
/// front, where no window of ours should come up. It takes neither keys nor
/// presses.
@MainActor
final class Notice {
  private var panel: NSPanel?
  private var hiding: Task<Void, Never>?
  private static let duration: Duration = .seconds(5)
  /// Below the menu bar.
  private static let margin: CGFloat = 12

  func show(_ text: String) {
    hide()
    let pointer = NSEvent.mouseLocation
    guard
      let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main
    else { return }
    let host = NoticeView(text)
    let size = host.fittingSize
    let area = screen.visibleFrame
    let panel = NSPanel(
      contentRect: CGRect(
        x: (area.midX - size.width / 2).rounded(), y: area.maxY - size.height - Self.margin,
        width: size.width, height: size.height),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.ignoresMouseEvents = true
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.level = .statusBar
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.contentView = host
    panel.orderFrontRegardless()
    self.panel = panel
    NSAccessibility.post(
      element: NSApp as Any, notification: .announcementRequested,
      userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    hiding = Task { [weak self] in
      try? await Task.sleep(for: Self.duration)
      guard !Task.isCancelled else { return }
      self?.hide()
    }
  }

  func hide() {
    hiding?.cancel()
    hiding = nil
    panel?.orderOut(nil)
    panel = nil
  }
}

/// The notice itself: a symbol and the words, on the system's material, in
/// a capsule.
final class NoticeView: NSVisualEffectView {
  convenience init(_ text: String) {
    self.init(frame: .zero)
    material = .popover
    state = .active
    wantsLayer = true
    layer?.masksToBounds = true
    let label = NSTextField(labelWithString: text)
    let symbol = NSImageView()
    symbol.image = NSImage(systemSymbolName: "hand.raised.fill", accessibilityDescription: nil)
    symbol.symbolConfiguration = .init(textStyle: .body)
    symbol.contentTintColor = .labelColor
    let content = HStack(spacing: 6, insets: .init(horizontal: 16, vertical: 10)) {
      symbol
      label
    }
    addSubview(content)
    content.pin(to: self)
  }

  override func layout() {
    super.layout()
    layer?.cornerRadius = bounds.height / 2
  }
}
