/// When a gesture that macOS refused for want of the permission is reported
/// as an error: the first time, and then not again until something has
/// worked in between. Every gesture tried without the permission is refused;
/// one error says so, a list of them says nothing more.
public struct RefusalAlarm: Equatable, Sendable {
  private var hasReported = false

  public init() {}

  /// macOS refused. Returns whether to report it as an error.
  public mutating func refused() -> Bool {
    defer { hasReported = true }
    return !hasReported
  }

  /// A call went through: the next refusal is news again.
  public mutating func succeeded() {
    hasReported = false
  }
}
