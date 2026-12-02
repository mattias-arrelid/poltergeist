import CoreGraphics
import Testing

@testable import PoltergeistCore

@Suite struct WindowListTests {
  let me: Int32 = 100
  let point = CGPoint(x: 50, y: 50)
  let big = CGRect(x: 0, y: 0, width: 1000, height: 800)

  func window(_ id: UInt32, pid: Int32, layer: Int = 0, bounds: CGRect? = nil) -> ListedWindow {
    ListedWindow(id: id, processID: pid, layer: layer, bounds: bounds ?? big)
  }

  @Test func ownWindowInFrontIsOurs() {
    let windows = [window(1, pid: me), window(2, pid: 200)]
    #expect(WindowList.ownWindow(at: point, in: windows, ownProcessID: me)?.id == 1)
  }

  @Test func ownWindowBehindAnotherApplicationIsNotOurs() {
    let windows = [window(2, pid: 200), window(1, pid: me)]
    #expect(WindowList.ownWindow(at: point, in: windows, ownProcessID: me) == nil)
  }

  @Test func ownFloatingPanelCountsEvenThoughItIsNotANormalWindow() {
    // The inspector floats above other windows (layer 3).
    let windows = [window(1, pid: me, layer: 3), window(2, pid: 200)]
    #expect(WindowList.ownWindow(at: point, in: windows, ownProcessID: me)?.id == 1)
  }

  @Test func looksPastOtherApplicationsOverlays() {
    // E.g. a transparent full-screen overlay above everything.
    let windows = [window(9, pid: 300, layer: 25), window(1, pid: me), window(2, pid: 200)]
    #expect(WindowList.ownWindow(at: point, in: windows, ownProcessID: me)?.id == 1)
  }

  @Test func floatingPanelOfAnotherApplicationComesBeforeTheWindowBeneath() {
    // Finder's Quick Look preview (layer 3) over a Finder window.
    let windows = [window(4, pid: 200, layer: 3), window(2, pid: 200), window(3, pid: 300)]
    let found = WindowList.candidates(at: point, in: windows, ownProcessID: me)
    #expect(found.map(\.id) == [4, 2])
  }

  @Test func candidatesLeaveOutOverlaysOurOwnWindowsAndWindowsElsewhere() {
    let elsewhere = CGRect(x: 500, y: 500, width: 100, height: 100)
    let windows = [
      window(9, pid: me, layer: 1000),  // the click shield
      window(8, pid: 300, layer: 24),  // the menu bar
      window(7, pid: 300, layer: 20),  // the Dock
      window(6, pid: 300, layer: -1),
      window(5, pid: 200, layer: 3, bounds: elsewhere),
      window(1, pid: me),
      window(2, pid: 200),
    ]
    let found = WindowList.candidates(at: point, in: windows, ownProcessID: me)
    #expect(found.map(\.id) == [2])
    #expect(WindowList.candidates(at: point, in: [], ownProcessID: me).isEmpty)
  }

  @Test func windowsElsewhereDoNotCount() {
    let elsewhere = CGRect(x: 500, y: 500, width: 100, height: 100)
    let windows = [window(1, pid: me, bounds: elsewhere), window(2, pid: 200)]
    #expect(WindowList.ownWindow(at: point, in: windows, ownProcessID: me) == nil)
  }

  @Test func emptyListHasNoOwnWindow() {
    #expect(WindowList.ownWindow(at: point, in: [], ownProcessID: me) == nil)
  }
}

@Suite struct ClickShieldWindowListTests {
  let me: Int32 = 100
  let point = CGPoint(x: 50, y: 50)
  let big = CGRect(x: 0, y: 0, width: 1000, height: 800)

  func window(_ id: UInt32, pid: Int32, layer: Int = 0) -> ListedWindow {
    ListedWindow(id: id, processID: pid, layer: layer, bounds: big)
  }

  @Test func theShieldIsLookedThrough() {
    // Shield (ours, on top), then another app's window: not "our own window".
    let windows = [window(9, pid: me, layer: 1000), window(2, pid: 200)]
    #expect(WindowList.ownWindow(at: point, in: windows, ownProcessID: me, ignoring: [9]) == nil)
    #expect(WindowList.ownWindow(at: point, in: windows, ownProcessID: me)?.id == 9)
  }

  @Test func ourRealWindowsBeneathTheShieldStillCount() {
    let windows = [window(9, pid: me, layer: 1000), window(1, pid: me), window(2, pid: 200)]
    #expect(WindowList.ownWindow(at: point, in: windows, ownProcessID: me, ignoring: [9])?.id == 1)
  }

  @Test func pressIsOnlySafeWhenTheShieldIsOnTop() {
    let shieldOnTop = [window(9, pid: me, layer: 1000), window(2, pid: 200)]
    let somethingAbove = [window(5, pid: 300, layer: 2000), window(9, pid: me, layer: 1000)]
    #expect(WindowList.isFrontmost([9], at: point, in: shieldOnTop))
    #expect(!WindowList.isFrontmost([9], at: point, in: somethingAbove))
    #expect(!WindowList.isFrontmost([9], at: point, in: []))
    #expect(!WindowList.isFrontmost([9], at: CGPoint(x: 5000, y: 5000), in: shieldOnTop))
  }
}
