import AppKit
import SwiftUI

/// A plain, resizable window around SwiftUI content, created the first time
/// it is shown: one view, or tabs in the toolbar, as a settings window has
/// them. (SwiftUI's own scenes can only be opened from inside a view, which
/// rules out opening one from the menu bar item or on app reopen; its
/// `Settings` scene, which would give the tabs, needs a SwiftUI `App`.)
@MainActor
final class HostedWindow: NSObject, NSWindowDelegate {
  /// One tab: its label and symbol in the toolbar, and its content.
  @MainActor struct Tab {
    let label: String
    let systemImage: String
    fileprivate let makeController: @MainActor () -> NSViewController

    init<Content: View>(
      _ label: String, systemImage: String, content: @escaping () -> Content
    ) {
      self.label = label
      self.systemImage = systemImage
      makeController = { HostedWindow.hosting(content()) }
    }
  }

  private let title: String
  private let frameName: String
  private let isFloating: Bool
  private let tabs: [Tab]
  private let makeContent: () -> NSViewController
  private let onVisibilityChange: (Bool) -> Void
  private var window: NSWindow?
  private var tabController: NSTabViewController?
  private var isVisible = false

  /// A window of one view.
  ///
  /// - Parameters:
  ///   - frameName: under which the window's position and size are remembered.
  ///   - isFloating: stay above other applications' windows.
  ///   - onVisibilityChange: called before the window is first brought
  ///     forward, and when it has closed.
  init<Content: View>(
    title: String, frameName: String, isFloating: Bool = false,
    content: @escaping () -> Content, onVisibilityChange: @escaping (Bool) -> Void
  ) {
    self.title = title
    self.frameName = frameName
    self.isFloating = isFloating
    tabs = []
    makeContent = { HostedWindow.hosting(content()) }
    self.onVisibilityChange = onVisibilityChange
  }

  /// A window of tabs, chosen in its toolbar; its title is the tab's label.
  init(
    frameName: String, tabs: [Tab], onVisibilityChange: @escaping (Bool) -> Void
  ) {
    title = ""
    self.frameName = frameName
    isFloating = false
    self.tabs = tabs
    makeContent = {
      let controller = NSTabViewController()
      controller.tabStyle = .toolbar
      for tab in tabs {
        let child = tab.makeController()
        child.title = tab.label
        let item = NSTabViewItem(viewController: child)
        item.label = tab.label
        item.image = NSImage(systemSymbolName: tab.systemImage, accessibilityDescription: nil)
        controller.addTabViewItem(item)
      }
      return controller
    }
    self.onVisibilityChange = onVisibilityChange
  }

  /// Shows the window, at the tab with that label if one is given, and
  /// otherwise at the tab it was left at.
  func show(tab label: String? = nil) {
    let window = window ?? makeWindow()
    self.window = window
    if let label, let index = tabs.firstIndex(where: { $0.label == label }) {
      tabController?.selectedTabViewItemIndex = index
    }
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

  /// The content sets the window's minimum size and nothing else: the
  /// window keeps the size the user gave it whatever is being displayed,
  /// and whichever tab.
  private static func hosting(_ view: some View) -> NSViewController {
    let host = NSHostingController(rootView: view)
    host.sizingOptions = [.minSize]
    return host
  }

  private func makeWindow() -> NSWindow {
    let content = makeContent()
    tabController = content as? NSTabViewController
    let window = NSWindow(contentViewController: content)
    if let tabController {
      // A tab's hosting controller sets no minimum on a window it is not
      // the content of, and reports no size of its own: both are asked of
      // the tabs, and the largest taken, so that no tab is ever cut short.
      let tabs = tabController.tabViewItems.compactMap { $0.viewController as? any SizedContent }
      window.contentMinSize = CGSize(
        width: tabs.map(\.minimumSize.width).max() ?? 0,
        height: tabs.map(\.minimumSize.height).max() ?? 0)
      window.setContentSize(
        CGSize(
          width: tabs.map(\.idealSize.width).max() ?? 0,
          height: tabs.map(\.idealSize.height).max() ?? 0))
      window.toolbarStyle = .preference
    } else {
      // Start at the size the content would like; from then on it is the user's.
      window.setContentSize(content.view.fittingSize)
      window.title = title
    }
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

/// What a tab's content asks of the window.
@MainActor
private protocol SizedContent {
  /// The smallest the content can be laid out in.
  var minimumSize: CGSize { get }
  /// The size it would like.
  var idealSize: CGSize { get }
}

extension NSHostingController: SizedContent {
  fileprivate var minimumSize: CGSize { sizeThatFits(in: .zero) }
  /// Measured on this view, not a copy of it: for that moment it reports
  /// its own size, which `.minSize` alone does not.
  fileprivate var idealSize: CGSize {
    let options = sizingOptions
    sizingOptions.insert(.intrinsicContentSize)
    defer { sizingOptions = options }
    return view.fittingSize
  }
}

extension NSWindow {
  /// Puts the window where the user last left it, at the size they gave it,
  /// and keeps remembering; centred the first time.
  func restoreFrame(named name: String) {
    if !setFrameUsingName(name) { center() }
    // A frame saved before the content needed more room is grown to fit it.
    let least = frameRect(forContentRect: CGRect(origin: .zero, size: contentMinSize)).size
    if frame.width < least.width || frame.height < least.height {
      var grown = frame
      grown.size = CGSize(
        width: max(frame.width, least.width), height: max(frame.height, least.height))
      grown.origin.y -= grown.height - frame.height
      setFrame(grown, display: false)
    }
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
