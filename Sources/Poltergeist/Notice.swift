import AppKit
import PoltergeistCore
import SwiftUI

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
    let host = NSHostingView(rootView: NoticeView(text: text))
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

struct NoticeView: View {
  let text: String

  var body: some View {
    Label(text, systemImage: "hand.raised.fill")
      .padding(.horizontal, 16)
      .padding(.vertical, 10)
      .background(.regularMaterial, in: .capsule)
      .fixedSize()
  }
}
