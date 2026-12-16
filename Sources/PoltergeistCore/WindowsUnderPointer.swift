import CoreGraphics

/// A window as the window server lists it.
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

/// What a gesture at a point may be meant for.
public struct WindowsUnderPointer: Equatable, Sendable {
  /// The window of our own that is there, where one comes first. It is never
  /// asked about through Accessibility: for our own process the question is
  /// answered in place, on the asking thread, by AppKit and SwiftUI code that
  /// must only run on the main thread, which crashes.
  public private(set) var own: ListedWindow?
  /// Other applications' windows, front to back: the panels floating there,
  /// then the frontmost normal window, which covers whatever is behind it.
  /// More than one, because not every panel is a window to its application:
  /// the first that the application itself reports as one is the target.
  public private(set) var others: [ListedWindow] = []

  /// - Parameters:
  ///   - windows: the windows a press at the point would reach, front to
  ///     back: each the one the window server finds below the one before. No
  ///     further than needed is read, as each is a question to it.
  ///   - ignoring: windows to look through. Poltergeist's click shield is
  ///     one of its own windows and deliberately covers everything; what
  ///     matters is what lies beneath it.
  public init(
    _ windows: some Sequence<ListedWindow>, ownProcessID: Int32, ignoring: Set<UInt32> = []
  ) {
    for window in windows where !ignoring.contains(window.id) {
      if window.processID == ownProcessID {
        // Behind another application's panel it is not what is pointed at.
        if others.isEmpty { own = window }
        return
      }
      // The menu bar, the Dock, overlays: not windows, and looked past.
      if Self.windowLayers.contains(window.layer) { others.append(window) }
      // Whatever is behind a normal window, or behind the desktop, is covered.
      if window.layer <= Self.normalLayer { return }
    }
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
  static let windowLayers = normalLayer..<dockLayer
}
