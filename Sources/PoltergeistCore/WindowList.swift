import CoreGraphics

/// One entry of the system window list.
public struct ListedWindow: Equatable, Sendable {
  public var id: UInt32
  public var processID: Int32
  /// 0 for normal windows; floating panels, the menu bar, overlays etc. are higher.
  public var layer: Int
  /// Accessibility coordinates.
  public var bounds: CGRect

  public init(id: UInt32, processID: Int32, layer: Int, bounds: CGRect) {
    self.id = id
    self.processID = processID
    self.layer = layer
    self.bounds = bounds
  }
}

public enum WindowList {
  /// The window of our own process that is frontmost at `point`, if what is
  /// frontmost there is ours.
  ///
  /// This decides whether the Accessibility API may be asked about that
  /// point from a background thread. For another application the question is
  /// sent to that application; for our own process it is answered in place,
  /// on the asking thread, by AppKit and SwiftUI code that must only run on
  /// the main thread — which crashes.
  ///
  /// - Parameters:
  ///   - windows: every on-screen window, front to back, all layers.
  ///   - ignoring: windows to treat as absent. Poltergeist's click shield is
  ///     one of its own windows and deliberately covers everything; what
  ///     matters is what lies beneath it.
  public static func ownWindow(
    at point: CGPoint, in windows: [ListedWindow], ownProcessID: Int32,
    ignoring: Set<UInt32> = []
  ) -> ListedWindow? {
    for window in windows where window.bounds.contains(point) && !ignoring.contains(window.id) {
      if window.processID == ownProcessID { return window }
      // A normal window of another application covers whatever is behind it.
      // Other applications' higher layers (overlays, the menu bar, the Dock's
      // full-screen window) are often transparent, so look past them: wrongly
      // assuming "ours" only costs an ignored gesture, wrongly assuming
      // "theirs" crashes.
      if window.layer == normalLayer { return nil }
    }
    return nil
  }

  /// The layer of normal windows: `kCGNormalWindowLevel`. Core uses
  /// CoreGraphics for its geometry types only, so the value is named here.
  static let normalLayer = 0
  /// The Dock's layer: `kCGDockWindowLevel`.
  static let dockLayer = 20

  /// The layers a window that can be moved or resized lives on: normal
  /// windows and the panels applications float above them (Finder's Quick
  /// Look preview is on 3), up to but not including the Dock's. From there
  /// up it is the Dock, the menu bar and overlays.
  public static let windowLayers = normalLayer..<dockLayer

  /// Other applications' windows under `point` that may be the one a gesture
  /// is meant for, front to back: the panels floating there, then the
  /// frontmost normal window, which covers whatever is behind it.
  ///
  /// More than one, because a window on a higher layer need not be a real
  /// window at all (an overlay that draws nothing there). The caller takes
  /// the first that the application itself reports as a window.
  ///
  /// - Parameter windows: every on-screen window, front to back, all layers.
  public static func candidates(
    at point: CGPoint, in windows: [ListedWindow], ownProcessID: Int32
  ) -> [ListedWindow] {
    var found: [ListedWindow] = []
    for window in windows
    where window.processID != ownProcessID && windowLayers.contains(window.layer)
      && window.bounds.contains(point)
    {
      found.append(window)
      if window.layer == normalLayer { break }
    }
    return found
  }

  /// Whether one of the given windows is the very first thing under `point`.
  /// Asked before posting a synthetic press, which must land on the
  /// click shield and nowhere else.
  ///
  /// - Parameter seeThrough: processes whose overlay presses pass through.
  ///   A window of theirs is looked past only where it covers the whole of
  ///   the shield window at `point`, as VoiceOver's cursor overlay (above
  ///   everything, over every screen) does. Smaller windows of theirs — the
  ///   caption panel, the rotor, menus — take presses, and a press under
  ///   one of them is refused like under any other window.
  public static func isFrontmost(
    _ ids: Set<UInt32>, at point: CGPoint, in windows: [ListedWindow],
    seeThrough: Set<Int32> = []
  ) -> Bool {
    let here = windows.filter { $0.bounds.contains(point) }
    guard let shield = here.first(where: { ids.contains($0.id) }) else { return false }
    let first = here.first { window in
      !(seeThrough.contains(window.processID) && window.bounds.contains(shield.bounds))
    }
    return first.map { ids.contains($0.id) } ?? false
  }
}
