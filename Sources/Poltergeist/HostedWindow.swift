import AppKit
import SwiftUI

/// A plain, resizable window around a SwiftUI view, created the first time it
/// is shown. (SwiftUI's own scenes can only be opened from inside a view,
/// which rules out opening one from the menu bar item or on app reopen.)
@MainActor
final class HostedWindow<Content: View>: NSObject, NSWindowDelegate {
  private let title: String
  private let frameName: String
  private let isFloating: Bool
  private let content: () -> Content
  private let onVisibilityChange: (Bool) -> Void
  private var window: NSWindow?
  private var isVisible = false

  /// - Parameters:
  ///   - frameName: under which the window's position and size are remembered.
  ///   - isFloating: stay above other applications' windows.
  ///   - onVisibilityChange: called before the window is first brought
  ///     forward, and when it has closed.
  init(
    title: String, frameName: String, isFloating: Bool = false,
    content: @escaping () -> Content, onVisibilityChange: @escaping (Bool) -> Void
  ) {
    self.title = title
    self.frameName = frameName
    self.isFloating = isFloating
    self.content = content
    self.onVisibilityChange = onVisibilityChange
  }

  func show() {
    let window = window ?? makeWindow()
    self.window = window
    if !isVisible {
      isVisible = true
      onVisibilityChange(true)
    }
    window.bringToFront()
  }

  func windowWillClose(_ notification: Notification) {
    guard isVisible else { return }
    isVisible = false
    onVisibilityChange(false)
  }

  private func makeWindow() -> NSWindow {
    let host = NSHostingController(rootView: content())
    // The content sets the window's minimum size and nothing else: the
    // window keeps the size the user gave it whatever is being displayed.
    host.sizingOptions = [.minSize]
    let window = NSWindow(contentViewController: host)
    // Start at the size the content would like; from then on it is the user's.
    window.setContentSize(host.view.fittingSize)
    window.title = title
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
    window.isReleasedWhenClosed = false
    if isFloating {
      window.level = .floating
      window.hidesOnDeactivate = false
    }
    window.delegate = self
    window.restoreFrame(named: frameName)
    return window
  }
}

extension NSWindow {
  /// Puts the window where the user last left it, at the size they gave it,
  /// and keeps remembering; centred the first time.
  func restoreFrame(named name: String) {
    if !setFrameUsingName(name) { center() }
    setFrameAutosaveName(name)
  }

  /// Shows the window in front of everything and gives it keyboard focus.
  ///
  /// `NSApp.activate()` alone is a request: macOS may decline it while
  /// another app is active, and the window then opens behind that app's
  /// windows. `orderFrontRegardless()` puts the window on top whether or not
  /// the activation is granted.
  func bringToFront() {
    orderFrontRegardless()
    NSApp.activate()
    makeKeyAndOrderFront(nil)
  }
}
