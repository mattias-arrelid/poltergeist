import AppKit
import PoltergeistCore
import Synchronization

/// What a gesture needs from a window, whoever owns it.
protocol TargetWindow {
  /// Accessibility coordinates.
  var frame: CGRect? { get }
  /// The size the window has now, as the application reports it.
  func readSize() -> Result<CGSize, AccessibilityFailure>
  /// - Returns: why the window was not moved, where it says so.
  @discardableResult func setPosition(_ position: CGPoint) -> AccessibilityFailure?
  /// - Returns: why the window was not resized, where it says so.
  @discardableResult func setSize(_ size: CGSize) -> AccessibilityFailure?
  /// Brings the window to the front.
  ///
  /// - Returns: whether that took effect, and why a step of it did not,
  ///   where one says so.
  func focus() -> (isFrontmost: Bool, failure: AccessibilityFailure?)
}

extension AXWindow: TargetWindow {}

/// One of Poltergeist's own windows — Settings or the inspector — as the
/// target of a gesture.
///
/// Other applications' windows are driven through the Accessibility API, from
/// a background queue. Our own cannot be: an Accessibility call about this
/// process is answered in place, on the calling thread, by AppKit code that
/// must run on the main thread (see `AXWindow.find`). So our own windows are
/// driven through AppKit instead. Found on the main thread, where the gesture
/// begins; moved by handing each new frame back to the main thread.
final class OwnWindow: TargetWindow, Sendable {
  let info: WindowInfo
  private let windowNumber: Int
  private let minimumSize: CGSize
  /// The frame we last asked for, in Accessibility coordinates. Our own
  /// windows do what they are told, so this is also where the window is.
  private let current: Mutex<CGRect>

  /// The Poltergeist window that is frontmost at `point`, if what is there
  /// is one of ours and a real window (not the menu bar item or the click
  /// shield).
  @MainActor
  static func under(_ point: CGPoint) -> OwnWindow? {
    let shield = ClickShield.windowIDs.withLock { $0 }
    let listed = AXWindow.onScreenWindows()
    guard
      let own = WindowList.ownWindow(
        at: point, in: listed, ownProcessID: getpid(), ignoring: shield),
      let window = NSApp.window(withWindowNumber: Int(own.id)),
      window.styleMask.contains(.titled)
    else { return nil }
    return OwnWindow(window)
  }

  @MainActor
  private init(_ window: NSWindow) {
    let frame = ScreenSpace.flipped(window.frame)
    let contentMinimum = window.frameRect(
      forContentRect: CGRect(origin: .zero, size: window.contentMinSize)
    ).size
    windowNumber = window.windowNumber
    minimumSize = CGSize(
      width: max(window.minSize.width, contentMinimum.width),
      height: max(window.minSize.height, contentMinimum.height))
    current = Mutex(frame)
    info = WindowInfo(
      processID: getpid(),
      bundleIdentifier: Bundle.main.bundleIdentifier,
      applicationName: "Poltergeist",
      title: window.title,
      windowID: CGWindowID(window.windowNumber),
      frame: frame,
      canMove: true,
      canResize: window.styleMask.contains(.resizable),
      isFullScreen: window.styleMask.contains(.fullScreen),
      lookup: .own
    )
  }

  var frame: CGRect? { current.withLock { $0 } }
  func readSize() -> Result<CGSize, AccessibilityFailure> {
    .success(current.withLock { $0.size })
  }

  @discardableResult
  func setPosition(_ position: CGPoint) -> AccessibilityFailure? {
    apply(
      current.withLock { frame in
        frame.origin = position
        return frame
      })
    return nil
  }

  @discardableResult
  func setSize(_ size: CGSize) -> AccessibilityFailure? {
    // Respect the window's minimum ourselves, and report the result as the
    // size it took, so a resize from the left or top stays anchored.
    let clamped = CGSize(
      width: max(size.width, minimumSize.width), height: max(size.height, minimumSize.height))
    apply(
      current.withLock { frame in
        frame.size = clamped
        return frame
      })
    return nil
  }

  /// Catches up with a window that something else is moving — macOS, during
  /// a built-in move. Takes effect a moment later, on the main thread.
  func refresh() {
    let number = windowNumber
    DispatchQueue.main.async {
      guard let window = NSApp.window(withWindowNumber: number) else { return }
      let frame = ScreenSpace.flipped(window.frame)
      self.current.withLock { $0 = frame }
    }
  }

  func focus() -> (isFrontmost: Bool, failure: AccessibilityFailure?) {
    let number = windowNumber
    DispatchQueue.main.async {
      NSApp.window(withWindowNumber: number)?.bringToFront()
    }
    return (true, nil)
  }

  private func apply(_ frame: CGRect) {
    let number = windowNumber
    DispatchQueue.main.async {
      guard let window = NSApp.window(withWindowNumber: number) else { return }
      window.setFrame(ScreenSpace.flipped(frame), display: true)
    }
  }
}

/// AppKit puts the origin at the bottom-left of the primary screen, with y
/// growing upwards; Accessibility puts it at the top-left, y growing down.
/// Flipping converts either way.
@MainActor
enum ScreenSpace {
  /// The first screen is the primary one, whose top-left corner is the
  /// origin of the Accessibility coordinate space.
  private static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

  static func flipped(_ frame: CGRect) -> CGRect {
    CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
  }

  /// The pointer position in Accessibility coordinates.
  static var pointer: CGPoint {
    ResizeGeometry.accessibilityPoint(
      fromAppKit: NSEvent.mouseLocation, primaryScreenHeight: primaryHeight)
  }
}
