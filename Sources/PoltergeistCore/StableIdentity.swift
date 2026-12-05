/// Identities for the items of a list that has none of its own.
///
/// Gestures and their commands are plain values in preferences: no ids, and
/// any program may rewrite the list. A window that shows them still has to
/// know which row is which from one version of the list to the next, or
/// what belongs to a row (that it is selected, the text field being typed
/// in) ends up on another one.
public enum StableIdentity {
  /// The ids for `new`, taking over those of `old` wherever an item can be
  /// recognised. In order of preference, an item of `new` is:
  ///
  /// 1. the equal item at the same place: nothing happened to it;
  /// 2. an equal item from another place: it moved, because something
  ///    before it was added, removed or reordered;
  /// 3. the item at the same place, though it differs: it was edited;
  /// 4. new.
  ///
  /// No id is given out twice. Each rule is applied to the whole list before
  /// the next, so an item that was edited to look like its neighbour does
  /// not take the neighbour's identity.
  ///
  /// - Parameters:
  ///   - ids: the ids of `old`, one each.
  ///   - makeID: called for every item that is new.
  public static func carryOver<Value: Equatable, ID>(
    _ ids: [ID], of old: [Value], to new: [Value], makeID: () -> ID
  ) -> [ID] {
    precondition(ids.count == old.count, "one id for every old item")
    var result = [ID?](repeating: nil, count: new.count)
    var isTaken = [Bool](repeating: false, count: old.count)

    for index in new.indices where index < old.count && new[index] == old[index] {
      result[index] = ids[index]
      isTaken[index] = true
    }
    for index in new.indices where result[index] == nil {
      guard let source = old.indices.first(where: { !isTaken[$0] && old[$0] == new[index] })
      else { continue }
      result[index] = ids[source]
      isTaken[source] = true
    }
    for index in new.indices where result[index] == nil && index < old.count && !isTaken[index] {
      result[index] = ids[index]
      isTaken[index] = true
    }
    return result.map { $0 ?? makeID() }
  }
}
