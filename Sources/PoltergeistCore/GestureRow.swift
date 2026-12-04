import Foundation

/// A gesture as a row of the settings window: the gesture, and an identity
/// that lasts for as long as the row does.
///
/// Preferences hold gestures and commands as plain values, without ids, and
/// the list can be rewritten from outside at any moment. The identities are
/// made here, kept in memory only, and carried from one version of the list
/// to the next by `StableIdentity`.
public struct GestureRow: Identifiable, Equatable, Sendable {
  public let id: UUID
  public var gesture: WindowGesture {
    didSet {
      guard gesture.commands != oldValue.commands else { return }
      commandIDs = StableIdentity.carryOver(
        commandIDs, of: oldValue.commands, to: gesture.commands, makeID: UUID.init)
    }
  }
  /// One for each of the gesture's commands, in order.
  public private(set) var commandIDs: [UUID]

  public init(id: UUID = UUID(), gesture: WindowGesture) {
    self.id = id
    self.gesture = gesture
    commandIDs = gesture.commands.map { _ in UUID() }
  }

  /// Removes that command, and no other: which of two equal commands went
  /// is known here and need not be worked out.
  public mutating func removeCommand(_ id: UUID) {
    guard let index = commandIDs.firstIndex(of: id) else { return }
    var remaining = commandIDs
    remaining.remove(at: index)
    gesture.commands.remove(at: index)
    commandIDs = remaining
  }

  /// Rows for `gestures`, recognising those of `old` among them.
  public static func rows(for gestures: [WindowGesture], keeping old: [GestureRow]) -> [GestureRow]
  {
    let ids = StableIdentity.carryOver(
      old.map(\.id), of: old.map(\.gesture), to: gestures, makeID: UUID.init)
    let known = Dictionary(uniqueKeysWithValues: old.map { ($0.id, $0) })
    return zip(ids, gestures).map { id, gesture in
      guard var row = known[id] else { return GestureRow(id: id, gesture: gesture) }
      row.gesture = gesture
      return row
    }
  }
}
