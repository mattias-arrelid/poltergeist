import AppKit
import PoltergeistCore
import Synchronization

/// An invisible window over every screen that catches pointer presses.
///
/// Two kinds of gesture involve a press that must not reach the app under the
/// pointer: the user's real one (hold the keys, press, drag) and the virtual
/// one Poltergeist posts on the user's behalf. Either way the press has to go
/// *somewhere* — the system only reports a press for one that
/// was really delivered — so it goes here, to a window that does nothing with
/// it. Nothing is intercepted or rewritten; the click simply lands on us.
@MainActor
final class ClickShield {
  /// The shield's window ids, readable from any thread. The window lookup
  /// must see through the shield, and must not ask the Accessibility API
  /// about a point the shield covers (see `AXWindow.find`).
  nonisolated static let windowIDs = Mutex<Set<CGWindowID>>([])

  private var windows: [NSWindow] = []
  private(set) var isUp = false

  init() {
    // Screens can come, go and be rearranged while the shield is up; it has
    // to cover the new layout at once, not at the next raise.
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.isUp else { return }
        self.raise()
      }
    }
  }

  /// Covers every screen. Cheap to call repeatedly.
  func raise() {
    let frames = NSScreen.screens.map(\.frame)
    let isRebuilt = windows.map(\.frame) != frames
    if isRebuilt {
      for window in windows { window.orderOut(nil) }
      windows = frames.map(Self.makeWindow)
    }
    // Windows made while the shield is up have to go up too, and it is their
    // ids the window lookup must see through.
    guard !isUp || isRebuilt else { return }
    let wasUp = isUp
    isUp = true
    // The ids first: the window lookup runs on another thread, and must never
    // find a shield window it does not know to be ours. (Made with `defer:
    // false`, the windows have their numbers before they are shown.)
    Self.windowIDs.withLock { $0 = Set(windows.map { CGWindowID($0.windowNumber) }) }
    for window in windows { window.orderFrontRegardless() }
    trace(wasUp ? "click shield rebuilt for a new screen layout" : "click shield up")
  }

  func lower() {
    guard isUp else { return }
    isUp = false
    for window in windows { window.orderOut(nil) }
    Self.windowIDs.withLock { $0 = [] }
    trace("click shield down")
  }

  /// Whether a press at `point` (Accessibility coordinates) would land on the
  /// shield. Checked against the system's own window list, not assumed.
  ///
  /// VoiceOver covers every screen with its cursor overlay, above the
  /// shield; presses pass through it, so it is looked past (see
  /// `WindowList.isFrontmost`). Without that no virtual press was ever posted
  /// while VoiceOver ran.
  func isFrontmost(at point: CGPoint) -> Bool {
    guard isUp else { return false }
    let ids = Self.windowIDs.withLock { $0 }
    let windows = AXWindow.onScreenWindows()
    // Asked while a virtual press waits, for every movement and tick: which
    // processes are VoiceOver's is looked up only when the shield is not
    // first anyway.
    if WindowList.isFrontmost(ids, at: point, in: windows) { return true }
    let voiceOver = NSRunningApplication.runningApplications(
      withBundleIdentifier: Self.voiceOverBundleIdentifier
    ).map(\.processIdentifier)
    guard !voiceOver.isEmpty else { return false }
    return WindowList.isFrontmost(ids, at: point, in: windows, seeThrough: Set(voiceOver))
  }

  /// For the log, when a virtual press has waited: whose window is above
  /// the shield at `point`, or nil if the shield is not there at all yet.
  func applicationInFront(at point: CGPoint) -> String? {
    let ids = Self.windowIDs.withLock { $0 }
    let here = AXWindow.onScreenWindows().filter { $0.bounds.contains(point) }
    guard here.contains(where: { ids.contains($0.id) }),
      let first = here.first, !ids.contains(first.id)
    else { return nil }
    return WindowDriver.applicationLabel(first.processID)
  }

  private static let voiceOverBundleIdentifier = "com.apple.VoiceOver"

  private static func makeWindow(frame: CGRect) -> NSWindow {
    let window = ShieldWindow(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    // Above everything, so nothing else can be under the pointer first.
    window.level = .screenSaver
    window.collectionBehavior = [
      .canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary,
    ]
    window.isOpaque = false
    window.hasShadow = false
    // Practically invisible, but not fully transparent: the window server
    // lets clicks fall through pixels with no alpha at all.
    window.backgroundColor = NSColor(white: 0, alpha: 0.01)
    window.ignoresMouseEvents = false
    window.acceptsMouseMovedEvents = true
    window.hidesOnDeactivate = false
    window.isReleasedWhenClosed = false
    window.contentView = ShieldView(frame: CGRect(origin: .zero, size: frame.size))
    return window
  }
}

/// Never takes keyboard focus: catching a click must not deactivate the app
/// the user is working in.
private final class ShieldWindow: NSPanel {
  override var canBecomeKey: Bool { false }
  override var canBecomeMain: Bool { false }
}

/// Takes every mouse event and does nothing with it. The tracking area makes
/// mouse-moved events reach this window even though it is never key; the
/// gesture controller picks them up through its event monitors.
private final class ShieldView: NSView {
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    trackingAreas.forEach(removeTrackingArea)
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self,
        userInfo: nil))
  }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {}
  override func mouseDragged(with event: NSEvent) {}
  override func mouseUp(with event: NSEvent) {}
  override func mouseMoved(with event: NSEvent) {}
  override func rightMouseDown(with event: NSEvent) {}
  override func rightMouseUp(with event: NSEvent) {}
  override func scrollWheel(with event: NSEvent) {}
}

/// A press that Poltergeist starts and ends itself.
///
/// Posted as real events at the pointer, onto the click shield. From then on
/// the system reports a press, which is all that tools watching
/// for a drag look at.
enum VirtualPress {
  /// Marks our events, so the gesture controller can tell them from the
  /// user's and does not mistake its own press for one.
  private static let tag: Int64 = 0x504F_4C54  // "POLT"

  static func post(_ type: CGEventType, at point: CGPoint) {
    guard
      let source = CGEventSource(stateID: .hidSystemState),
      let event = CGEvent(
        mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
    else {
      trace("could not create a virtual mouse event")
      return
    }
    // No modifier keys: the receiver should see a plain press, whatever the
    // user is holding for the gesture.
    event.flags = []
    event.setIntegerValueField(.eventSourceUserData, value: tag)
    event.post(tap: .cghidEventTap)
  }

  static func isOurs(_ event: NSEvent) -> Bool {
    event.cgEvent?.getIntegerValueField(.eventSourceUserData) == tag
  }

  /// Whether the system reports a press right now — the same
  /// question other tools ask.
  static var systemReportsPress: Bool { NSEvent.pressedMouseButtons & primaryButton != 0 }

  /// The primary (left) button's bit in `NSEvent.pressedMouseButtons`: bit
  /// 0, as its documentation says. The SDK has no name for it.
  private static let primaryButton = 1 << 0
}
