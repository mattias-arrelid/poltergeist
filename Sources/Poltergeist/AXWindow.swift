import AXPrivate
import AppKit
import ApplicationServices
import CoreGraphics
import PoltergeistCore
import Synchronization

/// A snapshot of a window, safe to hand to other threads.
struct WindowInfo: Equatable, Sendable {
  var processID: pid_t
  var bundleIdentifier: String?
  var applicationName: String?
  var title: String?
  var windowID: CGWindowID?
  /// Accessibility coordinates.
  var frame: CGRect
  var canMove: Bool
  var canResize: Bool
  var isFullScreen: Bool
  var lookup: AXWindow.Lookup
}

/// Thin, synchronous wrapper around the Accessibility C API for one window.
///
/// Every call is IPC to the application that owns the window and blocks until
/// it answers, so this type is only used from `WindowDriver`'s queue.
struct AXWindow {
  let element: AXUIElement

  /// How long a single Accessibility call may block on an unresponsive application.
  private static let messagingTimeout: Float = 0.5

  static var isTrusted: Bool { AXIsProcessTrusted() }

  // MARK: Attributes

  var processID: pid_t {
    var pid: pid_t = 0
    AXUIElementGetPid(element, &pid)
    return pid
  }

  var title: String? { Self.attribute(element, kAXTitleAttribute) as? String }

  var isFullScreen: Bool { Self.attribute(element, "AXFullScreen") as? Bool ?? false }

  var position: CGPoint? {
    guard let value = Self.axValue(element, kAXPositionAttribute) else { return nil }
    var point = CGPoint.zero
    return AXValueGetValue(value, .cgPoint, &point) ? point : nil
  }

  var size: CGSize? {
    guard let value = Self.axValue(element, kAXSizeAttribute) else { return nil }
    var size = CGSize.zero
    return AXValueGetValue(value, .cgSize, &size) ? size : nil
  }

  var frame: CGRect? {
    guard let position, let size else { return nil }
    return CGRect(origin: position, size: size)
  }

  var canMove: Bool { isSettable(kAXPositionAttribute) }
  var canResize: Bool { isSettable(kAXSizeAttribute) }

  /// Makes this the focused window of the frontmost app, as clicking it
  /// would, and waits briefly for that to take effect.
  ///
  /// Mark the window main and raise it first, so it is already on top when
  /// its app comes forward. Then bring the app forward two ways: by asking
  /// the app itself through Accessibility, and by asking macOS to activate
  /// it. The second alone is only a request — macOS may decline it from an
  /// app that is not itself active, which a menu bar agent never is — and
  /// then the window stayed in the background.
  ///
  /// - Returns: whether the app was frontmost when we stopped waiting.
  @discardableResult
  func focus() -> Bool {
    let pid = processID
    AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue)
    AXUIElementPerformAction(element, kAXRaiseAction as CFString)
    let application = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(application, Self.messagingTimeout)
    AXUIElementSetAttributeValue(application, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
    let running = NSRunningApplication(processIdentifier: pid)
    running?.activate()

    // Tools watching for a drag check which window is focused at the first
    // movement; give the switch a moment to land before we move anything.
    let deadline = Date().addingTimeInterval(0.25)
    while running?.isActive != true, Date() < deadline {
      Thread.sleep(forTimeInterval: 0.01)
    }
    return running?.isActive == true
  }

  func setPosition(_ position: CGPoint) {
    var position = position
    guard let value = AXValueCreate(.cgPoint, &position) else { return }
    AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
  }

  func setSize(_ size: CGSize) {
    var size = size
    guard let value = AXValueCreate(.cgSize, &size) else { return }
    AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
  }

  /// The window's `CGWindowID`, the id other window tools use too. From the
  /// app's one private call; see `AXPrivate.h`.
  var windowID: CGWindowID? {
    var id = CGWindowID()
    guard _AXUIElementGetWindow(element, &id) == .success, id != kCGNullWindowID else { return nil }
    return id
  }

  /// Everything the inspector and signals want to know about the window.
  func describe(lookup: Lookup) -> WindowInfo? {
    guard let frame else { return nil }
    let pid = processID
    let application = NSRunningApplication(processIdentifier: pid)
    return WindowInfo(
      processID: pid,
      bundleIdentifier: application?.bundleIdentifier,
      applicationName: application?.localizedName,
      title: title,
      windowID: windowID,
      frame: frame,
      canMove: canMove,
      canResize: canResize,
      isFullScreen: isFullScreen,
      lookup: lookup
    )
  }

  /// How the window under the pointer was found.
  enum Lookup: String, Sendable {
    case hitTest = "accessibility hit-test"
    case windowList = "window list fallback"
    case own = "AppKit (Poltergeist's own window)"
  }

  enum Hit {
    case window(AXWindow, Lookup)
    /// Something of Poltergeist's own, which must not be asked about here:
    /// see `WindowList.ownWindow`. Its real windows are handled by `OwnWindow`.
    case own
    case none
  }

  /// The window under `point`.
  ///
  /// Called on a background queue, so it must never ask the Accessibility API
  /// about our own process: that is answered in place, on the calling thread,
  /// by AppKit/SwiftUI code that traps off the main thread. (This crashed the
  /// app whenever the inspector was open and the pointer crossed a Poltergeist
  /// window.)
  ///
  /// While the click shield is up, the first thing under any point is the
  /// shield — one of our own windows. The lookup then sees through it, and
  /// skips the Accessibility hit-test (which would be answered by the shield,
  /// in this process, on this background thread) in favour of the window list.
  static func find(at point: CGPoint) -> Hit {
    let ownProcessID = getpid()
    let shield = ClickShield.windowIDs.withLock { $0 }
    let listed = onScreenWindows(allLayers: true)
    if WindowList.ownWindow(at: point, in: listed, ownProcessID: ownProcessID, ignoring: shield)
      != nil
    {
      return .own
    }
    if shield.isEmpty, let element = hitElement(at: point) {
      // Belt and braces: whatever the window list said a moment ago, ask
      // nothing of an element of our own. Whose it is can be told without
      // asking it; one of our windows may have come up since the list was read.
      var processID: pid_t = 0
      AXUIElementGetPid(element, &processID)
      if processID == ownProcessID { return .none }
      if let window = window(containing: element) { return .window(window, .hitTest) }
    }
    for candidate in WindowList.candidates(at: point, in: listed, ownProcessID: ownProcessID) {
      if let window = accessibilityWindow(of: candidate) { return .window(window, .windowList) }
    }
    return .none
  }

  // MARK: Lookup

  private init(element: AXUIElement) {
    self.element = element
    AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
  }

  /// Asks the Accessibility hit-test for the element under the point.
  private static func hitElement(at point: CGPoint) -> AXUIElement? {
    let systemWide = AXUIElementCreateSystemWide()
    AXUIElementSetMessagingTimeout(systemWide, messagingTimeout)
    var hit: AXUIElement?
    guard
      AXUIElementCopyElementAtPosition(systemWide, Float(point.x), Float(point.y), &hit)
        == .success
    else { return nil }
    return hit
  }

  /// Walks up from an element to its window. Asks the element's application,
  /// so never for an element of our own.
  private static func window(containing hit: AXUIElement) -> AXWindow? {
    if attribute(hit, kAXRoleAttribute) as? String == kAXWindowRole {
      return AXWindow(element: hit)
    }
    guard let window = attribute(hit, kAXWindowAttribute),
      CFGetTypeID(window) == AXUIElementGetTypeID()
    else { return nil }
    return AXWindow(element: window as! AXUIElement)
  }

  /// For applications whose hit-test fails, and while the click shield is up:
  /// the window is taken from the window list (`WindowList.candidates`), and
  /// this finds the Accessibility window of that process with the same id.
  /// (Not "with the same frame": while a window is moving, the window list
  /// and the application disagree about where it is for a moment, and a
  /// lookup right after a move then found nothing.)
  ///
  /// Nil when the application does not report it as a window, as for an
  /// overlay on a higher layer.
  private static func accessibilityWindow(of target: ListedWindow) -> AXWindow? {
    let application = AXUIElementCreateApplication(target.processID)
    AXUIElementSetMessagingTimeout(application, messagingTimeout)
    guard let windows = attribute(application, kAXWindowsAttribute) as? [AXUIElement] else {
      return nil
    }
    let candidates = windows.map(AXWindow.init(element:))
    if let match = candidates.first(where: { $0.windowID == target.id }) { return match }
    // Only if the id cannot be had, and only for a normal window: the window
    // at the same place.
    guard target.layer == 0 else { return nil }
    return candidates.first { window in
      guard window.windowID == nil, let frame = window.frame else { return false }
      return abs(frame.minX - target.bounds.minX) <= 1 && abs(frame.minY - target.bounds.minY) <= 1
    }
  }

  /// On-screen windows, front to back: normal (layer 0) ones only, or all
  /// layers. Bounds are in Accessibility coordinates. Needs no Screen
  /// Recording permission, since we never read window names or contents.
  static func onScreenWindows(allLayers: Bool = false) -> [ListedWindow] {
    let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
      return []
    }
    return list.compactMap { entry in
      guard
        let layer = entry[kCGWindowLayer as String] as? Int,
        allLayers || layer == 0,
        let id = entry[kCGWindowNumber as String] as? CGWindowID,
        let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
        let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary,
        let bounds = CGRect(dictionaryRepresentation: boundsDictionary)
      else { return nil }
      return ListedWindow(id: id, processID: pid, layer: layer, bounds: bounds)
    }
  }

  // MARK: Helpers

  private func isSettable(_ name: String) -> Bool {
    var settable: DarwinBoolean = false
    return AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success
      && settable.boolValue
  }

  private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
      return nil
    }
    return value
  }

  private static func axValue(_ element: AXUIElement, _ name: String) -> AXValue? {
    guard let value = attribute(element, name), CFGetTypeID(value) == AXValueGetTypeID() else {
      return nil
    }
    return (value as! AXValue)
  }
}
