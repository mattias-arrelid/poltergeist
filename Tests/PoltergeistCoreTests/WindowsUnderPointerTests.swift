import CoreGraphics
import Testing

@testable import PoltergeistCore

@Suite struct WindowsUnderPointerTests {
  let me: Int32 = 100

  func window(_ id: UInt32, pid: Int32, layer: Int = 0) -> ListedWindow {
    ListedWindow(
      id: id, processID: pid, layer: layer, bounds: CGRect(x: 0, y: 0, width: 1000, height: 800))
  }

  func under(_ windows: [ListedWindow], ignoring: Set<UInt32> = []) -> WindowsUnderPointer {
    WindowsUnderPointer(windows, ownProcessID: me, ignoring: ignoring)
  }

  @Test func ownWindowInFrontIsOurs() {
    let found = under([window(1, pid: me), window(2, pid: 200)])
    #expect(found.own?.id == 1)
    #expect(found.others.isEmpty)
  }

  @Test func ownWindowBehindAnotherApplicationIsNotOurs() {
    let found = under([window(2, pid: 200), window(1, pid: me)])
    #expect(found.own == nil)
    #expect(found.others.map(\.id) == [2])
  }

  /// The inspector floats above other windows (layer 3).
  @Test func ownFloatingPanelCountsEvenThoughItIsNotANormalWindow() {
    #expect(under([window(1, pid: me, layer: 3), window(2, pid: 200)]).own?.id == 1)
  }

  /// Another application's panel that takes the press is what is pointed
  /// at, whatever of ours is behind it.
  @Test func ownWindowBehindAnothersPanelIsNotOurs() {
    let found = under([window(4, pid: 200, layer: 3), window(1, pid: me), window(2, pid: 200)])
    #expect(found.own == nil)
    #expect(found.others.map(\.id) == [4])
  }

  /// Finder's Quick Look preview (layer 3) over a Finder window.
  @Test func aFloatingPanelComesBeforeTheWindowBeneathAndNothingAfterThat() {
    let found = under([
      window(4, pid: 200, layer: 3), window(2, pid: 200), window(3, pid: 300),
    ])
    #expect(found.others.map(\.id) == [4, 2])
  }

  @Test func theMenuBarTheDockAndOverlaysAreLookedPast() {
    let found = under([
      window(8, pid: 300, layer: 24), window(7, pid: 300, layer: 20), window(2, pid: 200),
    ])
    #expect(found.others.map(\.id) == [2])
    #expect(under([window(9, pid: 300, layer: 25), window(1, pid: me)]).own?.id == 1)
  }

  @Test func theDesktopIsNoWindow() {
    #expect(under([window(6, pid: 300, layer: -1), window(2, pid: 200)]).others.isEmpty)
    #expect(under([]) == under([window(6, pid: 300, layer: -1)]))
  }

  @Test func theShieldIsLookedThrough() {
    let shield = window(9, pid: me, layer: 1000)
    #expect(under([shield, window(2, pid: 200)], ignoring: [9]).others.map(\.id) == [2])
    #expect(under([shield, window(2, pid: 200)]).own?.id == 9)
    #expect(under([shield, window(1, pid: me), window(2, pid: 200)], ignoring: [9]).own?.id == 1)
  }

  /// Each window is a question to the window server.
  @Test func noMoreWindowsAreReadThanNeeded() {
    var read: [UInt32] = []
    let windows = [window(4, pid: 200, layer: 3), window(2, pid: 200), window(3, pid: 300)]
    _ = WindowsUnderPointer(
      sequence(state: windows.makeIterator()) { iterator in
        let next = iterator.next()
        if let next { read.append(next.id) }
        return next
      }, ownProcessID: me)
    #expect(read == [4, 2])
  }
}
