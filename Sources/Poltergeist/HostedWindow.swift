import AppKit

/// A plain, resizable window around a view, created the first time it is
/// shown: one view, or tabs in the toolbar, as a settings window has them.
/// A tab's view is made when the tab is first shown.
@MainActor
final class HostedWindow: NSObject, NSWindowDelegate {
  /// One tab: its label and symbol in the toolbar, and its content.
  @MainActor struct Tab {
    let label: String
    let systemImage: String
    fileprivate let content: @MainActor () -> NSView

    init(_ label: String, systemImage: String, content: @escaping @MainActor () -> NSView) {
      self.label = label
      self.systemImage = systemImage
      self.content = content
    }
  }

  private let title: String
  private let frameName: String
  private let isFloating: Bool
  private let tabs: [Tab]
  private let content: (@MainActor () -> NSView)?
  private let minimumSize: CGSize
  private let idealSize: CGSize
  private let onVisibilityChange: (Bool) -> Void
  private var window: NSWindow?
  private var tabController: NSTabViewController?
  private var isVisible = false

  /// A window of one view.
  ///
  /// - Parameters:
  ///   - frameName: under which the window's position and size are remembered.
  ///   - isFloating: stay above other applications' windows.
  ///   - minimumSize: the smallest the window can be made; never smaller
  ///     than its content can be laid out in.
  ///   - idealSize: the size the window opens at the first time; from then
  ///     on it is the user's, whatever is being displayed.
  ///   - onVisibilityChange: called before the window is first brought
  ///     forward, and when it has closed.
  init(
    title: String, frameName: String, isFloating: Bool = false, minimumSize: CGSize,
    idealSize: CGSize, content: @escaping @MainActor () -> NSView,
    onVisibilityChange: @escaping (Bool) -> Void
  ) {
    self.title = title
    self.frameName = frameName
    self.isFloating = isFloating
    tabs = []
    self.content = content
    self.minimumSize = minimumSize
    self.idealSize = idealSize
    self.onVisibilityChange = onVisibilityChange
  }

  /// A window of tabs, chosen in its toolbar; its title is the tab's label.
  /// One size for every tab, so that switching tabs never resizes it.
  init(
    frameName: String, tabs: [Tab], minimumSize: CGSize, idealSize: CGSize,
    onVisibilityChange: @escaping (Bool) -> Void
  ) {
    title = ""
    self.frameName = frameName
    isFloating = false
    self.tabs = tabs
    content = nil
    self.minimumSize = minimumSize
    self.idealSize = idealSize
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

  private func makeWindow() -> NSWindow {
    let window: NSWindow
    if let content {
      let controller = ContentController(content)
      window = NSWindow(contentViewController: controller)
      window.title = title
      // What its content needs at the least, where that is more.
      let least = controller.view.fittingSize
      window.contentMinSize = CGSize(
        width: max(minimumSize.width, least.width), height: max(minimumSize.height, least.height))
    } else {
      let controller = NSTabViewController()
      controller.tabStyle = .toolbar
      for tab in tabs {
        let child = ContentController(tab.content)
        child.title = tab.label
        let item = NSTabViewItem(viewController: child)
        item.label = tab.label
        item.image = NSImage(systemSymbolName: tab.systemImage, accessibilityDescription: nil)
        controller.addTabViewItem(item)
      }
      tabController = controller
      window = NSWindow(contentViewController: controller)
      window.toolbarStyle = .preference
      window.contentMinSize = minimumSize
    }
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
    window.setContentSize(
      CGSize(
        width: max(idealSize.width, window.contentMinSize.width),
        height: max(idealSize.height, window.contentMinSize.height)))
    window.isReleasedWhenClosed = false
    // Tab reaches every control, whichever rows are there.
    window.autorecalculatesKeyViewLoop = true
    if isFloating {
      window.level = .floating
      window.hidesOnDeactivate = false
    }
    window.delegate = self
    window.restoreFrame(named: frameName)
    return window
  }
}

/// A view controller around a view, made when it is first needed.
private final class ContentController: NSViewController {
  private let content: @MainActor () -> NSView

  init(_ content: @escaping @MainActor () -> NSView) {
    self.content = content
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { nil }

  override func loadView() { view = content() }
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
