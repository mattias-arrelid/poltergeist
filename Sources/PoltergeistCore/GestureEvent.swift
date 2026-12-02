import CoreGraphics

/// What listeners are told when a gesture begins or ends.
///
/// The payload is published two ways: as the `userInfo` of a distributed
/// notification (`notificationFields`), and as `POLTERGEIST_*` environment
/// variables for a gesture's commands (`environment`). Only the commands get
/// the window's title.
public struct GestureEvent: Equatable, Sendable {
  public enum Phase: String, Sendable, CaseIterable {
    case begin
    case end
  }

  /// Name of the distributed notification. The notification's `object` is the
  /// gesture's keys (`fn+control`), so a listener can subscribe to one gesture.
  public static let notificationName = "com.arrelid.poltergeist.gesture"

  public var phase: Phase
  public var gesture: WindowGesture
  /// Window frame in Accessibility coordinates (origin top-left of the primary display).
  public var frame: CGRect
  public var processID: Int32
  public var bundleIdentifier: String?
  /// The `CGWindowID`, when it could be determined.
  public var windowID: UInt32?
  public var windowTitle: String?

  public init(
    phase: Phase,
    gesture: WindowGesture,
    frame: CGRect,
    processID: Int32,
    bundleIdentifier: String? = nil,
    windowID: UInt32? = nil,
    windowTitle: String? = nil
  ) {
    self.phase = phase
    self.gesture = gesture
    self.frame = frame
    self.processID = processID
    self.bundleIdentifier = bundleIdentifier
    self.windowID = windowID
    self.windowTitle = windowTitle
  }

  /// The payload of the distributed notification, as flat strings. Unknown
  /// values are omitted rather than sent empty.
  ///
  /// Any app under the account can read a notification, so only what macOS
  /// tells every app anyway belongs here. The window's title does not: macOS
  /// wants a permission before it gives out the titles of other apps'
  /// windows. A listener that has the permission looks it up by `windowID`.
  public var notificationFields: [String: String] {
    var fields: [String: String] = [
      "phase": phase.rawValue,
      "operation": gesture.operation.rawValue,
      "modifiers": gesture.keys,
      "pid": String(processID),
      "x": String(Int(frame.minX.rounded())),
      "y": String(Int(frame.minY.rounded())),
      "width": String(Int(frame.width.rounded())),
      "height": String(Int(frame.height.rounded())),
    ]
    if let bundleIdentifier { fields["bundleID"] = bundleIdentifier }
    if let windowID { fields["windowID"] = String(windowID) }
    return fields
  }

  /// Everything, for the log and for commands: `notificationFields` plus
  /// what stays inside Poltergeist and its commands.
  public var fields: [String: String] {
    var fields = notificationFields
    if let windowTitle { fields["windowTitle"] = windowTitle }
    return fields
  }

  /// `fields` as environment variables: `windowID` becomes `POLTERGEIST_WINDOW_ID`, and so on.
  public var environment: [String: String] {
    var environment: [String: String] = [:]
    for (key, value) in fields {
      environment["POLTERGEIST_" + Self.screamingSnakeCase(key)] = value
    }
    return environment
  }

  static func screamingSnakeCase(_ camelCase: String) -> String {
    var result = ""
    var previousWasLowercase = false
    for character in camelCase {
      if character.isUppercase && previousWasLowercase { result.append("_") }
      result.append(contentsOf: character.uppercased())
      previousWasLowercase = character.isLowercase
    }
    return result
  }
}
