import Testing

@testable import PoltergeistCore

@Suite struct StableIdentityTests {
  /// Carries ids 1, 2, 3, … of `old` over to `new`; new items get 100, 101, …
  private func ids(from old: [String], to new: [String]) -> [Int] {
    var next = 100
    return StableIdentity.carryOver(old.indices.map { $0 + 1 }, of: old, to: new) {
      defer { next += 1 }
      return next
    }
  }

  @Test func anUnchangedListKeepsItsIdentities() {
    #expect(ids(from: ["a", "b", "c"], to: ["a", "b", "c"]) == [1, 2, 3])
  }

  @Test func anEditedItemStaysTheSameItem() {
    #expect(ids(from: ["a", "b", "c"], to: ["a", "b!", "c"]) == [1, 2, 3])
  }

  @Test func removingAnItemLeavesTheOthersTheirIdentities() {
    #expect(ids(from: ["a", "b", "c"], to: ["b", "c"]) == [2, 3])
    #expect(ids(from: ["a", "b", "c"], to: ["a", "c"]) == [1, 3])
  }

  @Test func anAddedItemIsNew() {
    #expect(ids(from: ["a", "b"], to: ["a", "b", "c"]) == [1, 2, 100])
    #expect(ids(from: ["a", "b"], to: ["x", "a", "b"]) == [100, 1, 2])
  }

  @Test func reorderedItemsTakeTheirIdentitiesAlong() {
    #expect(ids(from: ["a", "b", "c"], to: ["c", "a", "b"]) == [3, 1, 2])
  }

  /// Typing in one row until it reads like the row above must not make it
  /// that row.
  @Test func anItemEditedIntoACopyOfItsNeighbourKeepsItsOwnIdentity() {
    #expect(ids(from: ["a", "ab"], to: ["a", "a"]) == [1, 2])
    #expect(ids(from: ["a", "ab"], to: ["ab", "ab"]) == [1, 2])
  }

  @Test func equalItemsKeepTheirPlaces() {
    #expect(ids(from: ["", "", ""], to: ["", "", ""]) == [1, 2, 3])
  }

  @Test func noIdentityIsGivenOutTwice() {
    #expect(ids(from: ["a"], to: ["a", "a", "a"]) == [1, 100, 101])
    #expect(ids(from: ["a", "b"], to: ["b", "b"]) == [1, 2])
  }

  @Test func anEmptyListOnEitherSide() {
    #expect(ids(from: [], to: ["a", "b"]) == [100, 101])
    #expect(ids(from: ["a", "b"], to: []).isEmpty)
  }

  @Test func aReplacedListKeepsWhatItCanByPlace() {
    #expect(ids(from: ["a", "b"], to: ["x", "y", "z"]) == [1, 2, 100])
  }
}
