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
  /// not known, and false, when `lookup` is `.windowListOnly`.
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
  /// (`AXUIElement.h`). Call once, at launch. Set on single elements instead,
  /// it missed those made before the first hit-test, which never runs while
  /// the click shield is up.
  static func limitMessaging() {
    AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), messagingTimeout)
  }

  /// How long `focus()` waits for the application to become active, and how
  /// often it looks in the meantime.
  private static let activationWait: TimeInterval = 0.25
  private static let activationPoll: TimeInterval = 0.01

  /// How far, in points, a window's position may be from the window list's
  /// and still be the same window, when there is no window id to match by.
  /// The two round differently.
  private static let samePlaceTolerance: CGFloat = 1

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
  ///   the first Accessibility call that failed, if one did. On macOS 27.3
  ///   this may be the first call that changes anything, and so the one an
  ///   *Ask First* grant asks the user about (docs/permissions.md).
  func focus() -> (isFrontmost: Bool, failure: AccessibilityFailure?) {
    let pid = processID
    let application = AXUIElementCreateApplication(pid)
    let failure = [
      AXUIElementSetAttributeValue(element, kAXMainAttribute as CFString, kCFBooleanTrue),
      AXUIElementPerformAction(element, kAXRaiseAction as CFString),
      AXUIElementSetAttributeValue(application, kAXFrontmostAttribute as CFString, kCFBooleanTrue),
    ].lazy.compactMap(AccessibilityFailure.init).first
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
    case hitTest = "accessibility hit-test"
    case windowList = "window list fallback"
    case own = "AppKit (Poltergeist's own window)"
    /// The inspector's readout while it asks no application (`listed(at:)`).
    case windowListOnly = "window list, its application not asked"
  }

  /// The window under the point as the window list has it, asking no
  /// application: the window a gesture would try first. For the
  /// inspector's readout: on macOS 27.3 every application asked shows in the
  /// menu bar as controlled by Poltergeist, and under a grant for chosen apps
  /// one not chosen would be asked at a hover (docs/permissions.md). Nil over
  /// a window of our own, which the inspector reads through AppKit.
  static func listed(at point: CGPoint) -> WindowInfo? {
    let ownProcessID = getpid()
    let listed = onScreenWindows()
    let shield = ClickShield.windowIDs.withLock { $0 }
    guard
      WindowList.ownWindow(at: point, in: listed, ownProcessID: ownProcessID, ignoring: shield)
        == nil,
      let window = WindowList.candidates(at: point, in: listed, ownProcessID: ownProcessID).first
    else { return nil }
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
      lookup: .windowListOnly)
  }

  enum Hit {
    case window(AXWindow, Lookup)
    /// Something of Poltergeist's own, which must not be asked about here:
    /// see `WindowList.ownWindow`. Its real windows are handled by `OwnWindow`.
    case own
    /// macOS refused to say: Poltergeist may not control this application
    /// (`processID`, where it is known), or any.
    case notPermitted(processID: pid_t?)
    /// Nothing was asked, because tccd says the permission is missing
    /// (`Permission.lastKnownGrant`). Whose window it is comes from the
    /// window list.
    case withoutPermission(processID: pid_t?)
    /// macOS 27.3, a grant for chosen apps: the window's application is not
    /// one of them, and was not asked.
    case notChosen(processID: pid_t)
    /// The application whose window is there did not answer in time.
    case noAnswer(processID: pid_t)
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
    let listed = onScreenWindows()
    if WindowList.ownWindow(at: point, in: listed, ownProcessID: ownProcessID, ignoring: shield)
      != nil
    {
      return .own
    }
    // Nothing is asked while tccd says the permission is missing: see
    // `Permission.lastKnownGrant`. Whose window it is comes from the list.
    let grant = Permission.lastKnownGrant.load(ordering: .relaxed)
    guard grant.mayAsk else {
      let candidate = WindowList.candidates(at: point, in: listed, ownProcessID: ownProcessID)
        .first
      return .withoutPermission(processID: candidate?.processID)
    }
    // Whether macOS refused a question on the way, and whose window it was
    // about: nothing found is then not the whole story.
    var isRefused = false
    var refusedProcessID: pid_t?
    // Under a grant for chosen apps: the first application passed over
    // because it is not one of them (`Permission.mayControl`). Passed over
    // as one that refuses is: only panels are ever looked past
    // (`WindowList.candidates`), and whether one is a real window or an
    // overlay that draws nothing there cannot be told without asking.
    var notChosen: pid_t?
    func isChosen(_ processID: pid_t) -> Bool {
      guard grant == .chosenApps,
        let bundleIdentifier = NSRunningApplication(processIdentifier: processID)?
          .bundleIdentifier
      else { return true }
      return Permission.mayControl(bundleIdentifier)
    }
    // Read again just before asking: the shield may have come up while the
    // window list was being read. `ClickShield.raise()` publishes the ids
    // before it shows the windows, so this leaves only the hit-test itself.
    // Not under a grant for chosen apps, where the system-wide element
    // fails every time (`cannotComplete`, measured by TypeWhisper on 27.3).
    if grant == .all, shield.isEmpty, ClickShield.windowIDs.withLock({ $0.isEmpty }) {
      switch hitElement(at: point) {
      case .success(let element):
        // Belt and braces: whatever the window list said a moment ago, ask
        // nothing of an element of our own. Whose it is can be told without
        // asking it; one of our windows may have come up since the list was read.
        var processID: pid_t = 0
        AXUIElementGetPid(element, &processID)
        if processID == ownProcessID { return .none }
        if let window = window(containing: element) { return .window(window, .hitTest) }
      case .failure(.notPermitted):
        isRefused = true
      case .failure:
        break
      }
    }
    // An application that did not answer is not asked again about its other
    // windows here: each question would wait out the timeout once more.
    var unanswered: pid_t?
    for candidate in WindowList.candidates(at: point, in: listed, ownProcessID: ownProcessID)
    where candidate.processID != unanswered {
      guard isChosen(candidate.processID) else {
        notChosen = notChosen ?? candidate.processID
        continue
      }
      switch accessibilityWindow(of: candidate) {
      case .success(let window?):
        return .window(window, .windowList)
      case .failure(.notPermitted):
        isRefused = true
        refusedProcessID = refusedProcessID ?? candidate.processID
      case .failure(.noAnswer):
        unanswered = unanswered ?? candidate.processID
      case .success(nil), .failure:
        continue
      }
    }
    if let notChosen { return .notChosen(processID: notChosen) }
    if isRefused { return .notPermitted(processID: refusedProcessID) }
    return unanswered.map { .noAnswer(processID: $0) } ?? .none
  }

  // MARK: Lookup

  private init(element: AXUIElement) {
    self.element = element
  }

  /// Asks the Accessibility hit-test for the element under the point.
  private static func hitElement(at point: CGPoint) -> Result<AXUIElement, AccessibilityFailure> {
    let systemWide = AXUIElementCreateSystemWide()
    var hit: AXUIElement?
    let error = AXUIElementCopyElementAtPosition(
      systemWide, Float(point.x), Float(point.y), &hit)
    if let failure = AccessibilityFailure(error) { return .failure(failure) }
    guard let hit else { return .failure(.noValue) }
    return .success(hit)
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
    return AXWindow(element: unsafeDowncast(window, to: AXUIElement.self))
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
  private static func accessibilityWindow(
    of target: ListedWindow
  ) -> Result<AXWindow?, AccessibilityFailure> {
    let application = AXUIElementCreateApplication(target.processID)
    let windows: [AXUIElement]
    switch copy(application, kAXWindowsAttribute) {
    case .success(let value): windows = value as? [AXUIElement] ?? []
    case .failure(let failure): return .failure(failure)
    }
    let candidates = windows.map(AXWindow.init(element:))
    if let match = candidates.first(where: { $0.windowID == target.id }) { return .success(match) }
    // Only if the id cannot be had, and only for a normal window: the window
    // at the same place.
    guard target.layer == 0 else { return .success(nil) }
    return .success(
      candidates.first { window in
        guard window.windowID == nil, let frame = window.frame else { return false }
        return abs(frame.minX - target.bounds.minX) <= Self.samePlaceTolerance
          && abs(frame.minY - target.bounds.minY) <= Self.samePlaceTolerance
      })
  }

  /// On-screen windows on every layer, front to back. Bounds are in
  /// Accessibility coordinates. Needs no Screen Recording permission, since
  /// we never read window names or contents.
  static func onScreenWindows() -> [ListedWindow] {
    let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
    guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
      return []
    }
    return list.compactMap { entry in
      guard
        let layer = entry[kCGWindowLayer as String] as? Int,
        let id = entry[kCGWindowNumber as String] as? CGWindowID,
        let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
        let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary,
        let bounds = CGRect(dictionaryRepresentation: boundsDictionary)
      else { return nil }
      return ListedWindow(id: id, processID: pid, layer: layer, bounds: bounds)
    }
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
