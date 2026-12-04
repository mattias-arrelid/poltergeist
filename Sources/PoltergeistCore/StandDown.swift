/// Decides when to stop believing that keys are held.
///
/// While the click shield is up it takes every press, so a shield that
/// outstays its welcome makes the whole screen unclickable. The keys the
/// gesture controller believes held come from the last event that told it;
/// if one is missed, they would stay held for ever. Once the system itself
/// has reported no keys at all for `after`, believe it.
///
/// The time is an input, so the decision can be tested without waiting.
public struct StandDown: Sendable {
  /// How long the system must report no keys at all before it is believed.
  /// Long enough that a key the system reports late cannot end a gesture.
  public static let after: Duration = .seconds(1)

  /// When the system first reported no keys while some were believed held.
  private var noKeysSince: ContinuousClock.Instant?

  public init() {}

  /// - Parameters:
  ///   - believed: the keys the gesture controller believes held.
  ///   - reported: the keys the system reports held now.
  /// - Returns: whether to stop believing `believed`.
  public mutating func shouldStandDown(
    believed: ModifierSet, reported: ModifierSet, at now: ContinuousClock.Instant
  ) -> Bool {
    guard reported.isEmpty, !believed.isEmpty else {
      noKeysSince = nil
      return false
    }
    let since = noKeysSince ?? now
    noKeysSince = since
    return now - since > Self.after
  }

  /// The shield is down: start afresh next time.
  public mutating func reset() {
    noKeysSince = nil
  }
}
