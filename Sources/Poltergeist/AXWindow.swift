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
  /// These three, and the title, are had only by asking the application:
  /// not known, and false, when `lookup` is `.windowServerOnly`.
  var canMove: Bool
  var canResize: Bool
  var isFullScreen: Bool
  var lookup: AXWindow.Lookup

  /// The application, by name for the log.
  var applicationLabel: String { applicationName ?? "pid \(processID)" }
}

/// Thin, synchronous wrapper around the Accessibility C API for one window.
///
/// Every call is IPC to the application that owns the window and blocks until
/// it answers, so this type is only used from `WindowDriver`'s queue.
struct AXWindow {
  let element: AXUIElement

  /// How long a single Accessibility call may block on an unresponsive
  /// application. macOS's own default is about 6 s.
  private static let messagingTimeout: Float = 0.5

  /// Sets `messagingTimeout` for every Accessibility call this process
  /// makes: set on the system-wide element, it is the global timeout
  /// (`AXUIElement.h`). Call once, at launch. Set on a single element
  /// instead, it does not carry to the elements that one answers with.
  static func limitMessaging() {
    AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), messagingTimeout)
  }

  /// How long `focus()` waits for the application to become active, and how
  /// often it looks in the meantime.
  private static let activationWait: TimeInterval = 0.25
  private static let activationPoll: TimeInterval = 0.01

  // MARK: Attributes

  var processID: pid_t {
    var pid: pid_t = 0
    AXUIElementGetPid(element, &pid)
    return pid
  }

  /// The SDK declares no constant for this attribute; every app that has
  /// a full-screen mode answers to it.
  private static let fullScreenAttribute = "AXFullScreen"

  func readSize() -> Result<CGSize, AccessibilityFailure> {
    Self.copy(element, kAXSizeAttribute).flatMap { value in
      Self.size(of: value).map(Result.success) ?? .failure(.noValue)
    }
  }

  /// Position and size, asked in one round trip.
  var frame: CGRect? {
    guard let values = try? Self.copy(element, [kAXPositionAttribute, kAXSizeAttribute]).get(),
      let position = (try? values[0].get()).flatMap(Self.point(of:)),
      let size = (try? values[1].get()).flatMap(Self.size(of:))
    else { return nil }
    return CGRect(origin: position, size: size)
  }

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
  /// - Returns: whether the app was frontmost when we stopped waiting, and
  ///   the first Accessibility call that failed, if one did.
  func focus() -> (isFrontmost: Bool, failure: AccessibilityFailure?) {
    let pid = processID
    let raised = [
      AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue),
      AXUIElementPerformAction(element, kAXRaiseAction as CFString),
    ].lazy.compactMap(AccessibilityFailure.init).first
    let broughtForward: AccessibilityFailure? =
      switch Permission.application(pid) {
      case .success(let application):
        AccessibilityFailure(
          AXUIElementSetAttributeValue(
            application, kAXFrontmostAttribute as CFString, kCFBooleanTrue))
      case .failure(let refusal): refusal
      }
    let failure = raised ?? broughtForward
    let running = NSRunningApplication(processIdentifier: pid)
    running?.activate()

    // Tools watching for a drag check which window is focused at the first
    // movement; give the switch a moment to land before we move anything.
    let deadline = Date().addingTimeInterval(Self.activationWait)
    while running?.isActive != true, Date() < deadline {
      Thread.sleep(forTimeInterval: Self.activationPoll)
    }
    return (running?.isActive == true, failure)
  }

  @discardableResult
  func setPosition(_ position: CGPoint) -> AccessibilityFailure? {
    var position = position
    guard let value = AXValueCreate(.cgPoint, &position) else { return .refused }
    return AccessibilityFailure(
      AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value))
  }

  @discardableResult
  func setSize(_ size: CGSize) -> AccessibilityFailure? {
    var size = size
    guard let value = AXValueCreate(.cgSize, &size) else { return .refused }
    return AccessibilityFailure(
      AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value))
  }

  /// The window's `CGWindowID`, the id other window tools use too. From the
  /// private `_AXUIElementGetWindow`; see `AXPrivate.h`.
  var windowID: CGWindowID? {
    var id = CGWindowID()
    guard _AXUIElementGetWindow(element, &id) == .success, id != kCGNullWindowID else { return nil }
    return id
  }

  /// Everything the inspector and signals want to know about the window, or
  /// why the window would not say.
  ///
  /// The attributes are asked in one round trip: an application that does
  /// not answer then costs one timeout, not one for each. The position comes
  /// first: where macOS refuses, this is where it says so.
  func describe(lookup: Lookup) -> Result<WindowInfo, AccessibilityFailure> {
    let values: [Result<CFTypeRef, AccessibilityFailure>]
    switch Self.copy(
      element,
      [kAXPositionAttribute, kAXSizeAttribute, kAXTitleAttribute, Self.fullScreenAttribute])
    {
    case .success(let copied): values = copied
    case .failure(let failure): return .failure(failure)
    }
    let position: CGPoint
    switch values[0] {
    case .success(let value):
      guard let point = Self.point(of: value) else { return .failure(.noValue) }
      position = point
    case .failure(let failure): return .failure(failure)
    }
    guard let size = (try? values[1].get()).flatMap(Self.size(of:)) else {
      return .failure(.noValue)
    }
    let frame = CGRect(origin: position, size: size)
    // An application that stops answering here is one that did not answer,
    // not a window that cannot be moved. Any other failure means no.
    let canMove = isSettable(kAXPositionAttribute)
    let canResize = isSettable(kAXSizeAttribute)
    for answer in [canMove, canResize] {
      if case .failure(.noAnswer) = answer { return .failure(.noAnswer) }
    }
    let pid = processID
    let application = NSRunningApplication(processIdentifier: pid)
    return .success(
      WindowInfo(
        processID: pid,
        bundleIdentifier: application?.bundleIdentifier,
        applicationName: application?.localizedName,
        title: (try? values[2].get()) as? String,
        windowID: windowID,
        frame: frame,
        canMove: (try? canMove.get()) ?? false,
        canResize: (try? canResize.get()) ?? false,
        isFullScreen: (try? values[3].get()) as? Bool ?? false,
        lookup: lookup
      ))
  }

  /// How the window under the pointer was found.
  enum Lookup: String, Sendable {
    case windowID = "window server, matched by id"
    case sheet = "window server, the window its sheet belongs to"
    case hitTest = "window server, then a hit-test in its application"
    case own = "AppKit (Poltergeist's own window)"
    /// The inspector's readout while it asks no application (`listed(_:)`).
    case windowServerOnly = "window server, its application not asked"
  }

  /// A window as the window server has it, its application not asked: for the
  /// inspector's readout, of the window a gesture would try first. macOS
  /// shows every application asked in the menu bar as controlled by
  /// Poltergeist, and under a grant for chosen apps one not chosen would be
  /// asked at a hover (docs/permissions.md).
  static func listed(_ window: ListedWindow) -> WindowInfo {
    let application = NSRunningApplication(processIdentifier: window.processID)
    return WindowInfo(
      processID: window.processID,
      bundleIdentifier: application?.bundleIdentifier,
      applicationName: application?.localizedName,
      title: nil,
      windowID: window.id,
      frame: window.bounds,
      canMove: false,
      canResize: false,
      isFullScreen: false,
      lookup: .windowServerOnly)
  }

  enum Hit {
    case window(AXWindow, Lookup)
    /// Something of Poltergeist's own, which must not be asked about here:
    /// see `WindowsUnderPointer.own`. Its real windows are `OwnWindow`'s.
    case own
    /// There is a window, but its application could not be asked, or did not
    /// answer, and why.
    case refused(AccessibilityFailure, processID: pid_t?)
    case none
  }

  /// The window at `point` to act on, of those the window server found there.
  ///
  /// Which process each belongs to is known before anything is asked, so
  /// our own is never asked about from this (background) queue, and every
  /// application is asked only through `Permission.application(_:)`. The
  /// same way under every kind of grant, and with the click shield up or not.
  static func find(_ under: WindowsUnderPointer, at point: CGPoint) -> Hit {
    if under.own != nil { return .own }
    // Said also where there is no window: nothing works without it.
    if Permission.lastKnownGrant.load(ordering: .relaxed) == .none {
      return .refused(.withoutPermission, processID: under.others.first?.processID)
    }
    // The first window that could not be asked about: nothing found behind it
    // is then not the whole story. Only panels are looked past
    // (`WindowsUnderPointer`), and whether one is a window cannot be told
    // without asking.
    var refused: Hit?
    // An application that did not answer is not asked again about its other
    // windows here: each question would wait out the timeout once more.
    var unanswered: pid_t?
    for candidate in under.others where candidate.processID != unanswered {
      switch accessibilityWindow(of: candidate, at: point) {
      case .success(let (window, lookup)?):
        return .window(window, lookup)
      case .success(nil):
        continue
      case .failure(let failure):
        if failure == .noAnswer { unanswered = candidate.processID }
        if failure == .noAnswer || failure.wantsThePermission {
          refused = refused ?? .refused(failure, processID: candidate.processID)
        }
      }
    }
    return refused ?? .none
  }

  // MARK: Lookup

  private init(element: AXUIElement) {
    self.element = element
  }

  /// The Accessibility window of a window the window server found: the one
  /// its application reports with the same id. (Not "with the same frame":
  /// while a window is moving, the window server and the application disagree
  /// about where it is for a moment.)
  ///
  /// A sheet (a Save dialog, say) is a window of its own to the window
  /// server, but a child of the window it belongs to, not one of the
  /// application's windows. That window is the one to act on: a sheet says it
  /// can be moved, answers that it was, and stays where it is, while its
  /// window takes it along (measured on 27.3, TextEdit).
  ///
  /// Last, the application is asked what is at the point. Only for a normal
  /// window: asked about a panel it does not report, an application could
  /// answer with a window of its own further back. A refusal here is not
  /// about the application, which has just answered: what is inside a Save
  /// dialog is drawn by a helper process, which a grant for chosen apps does
  /// not cover.
  ///
  /// Nil when the application does not report it as a window, as for an
  /// overlay on a higher layer.
  private static func accessibilityWindow(
    of target: ListedWindow, at point: CGPoint
  ) -> Result<(AXWindow, Lookup)?, AccessibilityFailure> {
    Permission.application(target.processID).flatMap { application in
      switch copy(application, kAXWindowsAttribute) {
      case .success(let value):
        let windows = (value as? [AXUIElement] ?? []).map(AXWindow.init(element:))
        if let match = windows.first(where: { $0.windowID == target.id }) {
          return .success((match, .windowID))
        }
        if let parent = windows.first(where: { hasSheet(target.id, in: $0.element) }) {
          return .success((parent, .sheet))
        }
      case .failure(let failure) where failure == .noAnswer || failure.wantsThePermission:
        return .failure(failure)
      case .failure:
        break
      }
      guard target.layer == 0 else { return .success(nil) }
      var hit: AXUIElement?
      let error = AXUIElementCopyElementAtPosition(
        application, Float(point.x), Float(point.y), &hit)
      if AccessibilityFailure(error) == .noAnswer { return .failure(.noAnswer) }
      return .success(hit.flatMap(window(containing:)).map { ($0, .hitTest) })
    }
  }

  /// Whether the sheet with that window id hangs from `element`, or from one
  /// of its sheets: "Replace the file?" is a sheet on the Save dialog's.
  private static func hasSheet(_ id: CGWindowID, in element: AXUIElement) -> Bool {
    let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
    return children.contains { child in
      attribute(child, kAXRoleAttribute) as? String == kAXSheetRole
        && (AXWindow(element: child).windowID == id || hasSheet(id, in: child))
    }
  }

  /// Walks up from an element to its window.
  private static func window(containing hit: AXUIElement) -> AXWindow? {
    if attribute(hit, kAXRoleAttribute) as? String == kAXWindowRole {
      return AXWindow(element: hit)
    }
    guard let window = attribute(hit, kAXWindowAttribute),
      CFGetTypeID(window) == AXUIElementGetTypeID()
    else { return nil }
    return AXWindow(element: unsafeDowncast(window, to: AXUIElement.self))
  }

  // MARK: Helpers

  private func isSettable(_ name: String) -> Result<Bool, AccessibilityFailure> {
    var settable: DarwinBoolean = false
    let error = AXUIElementIsAttributeSettable(element, name as CFString, &settable)
    if let failure = AccessibilityFailure(error) { return .failure(failure) }
    return .success(settable.boolValue)
  }

  private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    try? copy(element, name).get()
  }

  private static func copy(
    _ element: AXUIElement, _ name: String
  ) -> Result<CFTypeRef, AccessibilityFailure> {
    var value: CFTypeRef?
    let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
    if let failure = AccessibilityFailure(error) { return .failure(failure) }
    guard let value else { return .failure(.noValue) }
    return .success(value)
  }

  /// Several attributes in one round trip. The call as a whole can fail
  /// (macOS refused, the application did not answer); otherwise each
  /// attribute has its value, or the failure for it alone.
  private static func copy(
    _ element: AXUIElement, _ names: [String]
  ) -> Result<[Result<CFTypeRef, AccessibilityFailure>], AccessibilityFailure> {
    var values: CFArray?
    let error = AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &values)
    if let failure = AccessibilityFailure(error) { return .failure(failure) }
    guard let values = values as? [CFTypeRef], values.count == names.count else {
      return .failure(.noValue)
    }
    return .success(values.map(attributeResult(of:)))
  }

  /// One value from `copy(_:_:)`: without the option to stop at the first
  /// error, a failure for one attribute comes as an `AXValue` holding the
  /// `AXError`, and no value as `CFNull`.
  private static func attributeResult(of value: CFTypeRef) -> Result<
    CFTypeRef, AccessibilityFailure
  > {
    if CFGetTypeID(value) == CFNullGetTypeID() { return .failure(.noValue) }
    guard CFGetTypeID(value) == AXValueGetTypeID() else { return .success(value) }
    let axValue = unsafeDowncast(value, to: AXValue.self)
    guard AXValueGetType(axValue) == .axError else { return .success(value) }
    var error = AXError.success
    guard AXValueGetValue(axValue, .axError, &error) else { return .failure(.noValue) }
    return .failure(AccessibilityFailure(error) ?? .noValue)
  }

  private static func point(of value: CFTypeRef) -> CGPoint? {
    guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var point = CGPoint.zero
    return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgPoint, &point) ? point : nil
  }

  private static func size(of value: CFTypeRef) -> CGSize? {
    guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var size = CGSize.zero
    return AXValueGetValue(unsafeDowncast(value, to: AXValue.self), .cgSize, &size) ? size : nil
  }
}

extension AccessibilityFailure {
  /// `nil` for `.success`.
  init?(_ error: AXError) {
    switch error {
    case .success: return nil
    case .apiDisabled: self = .notPermitted
    case .cannotComplete: self = .noAnswer
    case .invalidUIElement: self = .gone
    case .attributeUnsupported, .actionUnsupported, .notImplemented,
      .parameterizedAttributeUnsupported:
      self = .unsupported(error.rawValue)
    case .illegalArgument: self = .refused
    case .noValue: self = .noValue
    default: self = .other(error.rawValue)
    }
  }

  /// The `AXError` it was made from; `nil` where nothing was asked.
  var error: AXError? {
    switch self {
    case .notPermitted: .apiDisabled
    case .withoutPermission: nil
    case .notChosen: nil
    case .noAnswer: .cannotComplete
    case .gone: .invalidUIElement
    case .refused: .illegalArgument
    case .noValue: .noValue
    case .unsupported(let code), .other(let code): AXError(rawValue: code)
    }
  }

  /// `reason`, and the `AXError` behind it by name and number: "it did not
  /// answer in time (AXError.cannotComplete, -25204)".
  var logReason: String {
    error.map { "\(reason) (\($0.logName))" } ?? reason
  }
}

extension AXError {
  /// "AXError.cannotComplete, -25204". Swift prints an `AXError` as its raw
  /// value only, so the names are written out here, as the SDK spells them.
  var logName: String {
    let name: String? =
      switch self {
      case .success: "success"
      case .failure: "failure"
      case .illegalArgument: "illegalArgument"
      case .invalidUIElement: "invalidUIElement"
      case .invalidUIElementObserver: "invalidUIElementObserver"
      case .cannotComplete: "cannotComplete"
      case .attributeUnsupported: "attributeUnsupported"
      case .actionUnsupported: "actionUnsupported"
      case .notificationUnsupported: "notificationUnsupported"
      case .notImplemented: "notImplemented"
      case .notificationAlreadyRegistered: "notificationAlreadyRegistered"
      case .notificationNotRegistered: "notificationNotRegistered"
      case .apiDisabled: "apiDisabled"
      case .noValue: "noValue"
      case .parameterizedAttributeUnsupported: "parameterizedAttributeUnsupported"
      case .notEnoughPrecision: "notEnoughPrecision"
      @unknown default: nil
      }
    return "AXError\(name.map { ".\($0)" } ?? ""), \(rawValue)"
  }
}
