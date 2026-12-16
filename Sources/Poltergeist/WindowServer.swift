import AppKit
import PoltergeistCore

/// What the window server says is under a point. It answers for every
/// application's windows, asks no application, and needs no permission.
@MainActor
enum WindowServer {
  /// The windows a press at `point` (Accessibility coordinates) would reach:
  /// the first is the one it would land on, each next one what lies beneath.
  ///
  /// Asked of the window server (`NSWindow.windowNumber(at:belowWindowWithWindowNumber:)`)
  /// and not worked out from the window list's frames: a window can cover a
  /// point without taking presses there, as a transparent overlay over
  /// the whole screen does, and only the window server knows which do.
  static func windows(at point: CGPoint) -> some Sequence<ListedWindow> {
    let location = ScreenSpace.flipped(point)
    return sequence(first: 0) { number in
      let below = NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: number)
      return below > 0 ? below : nil
    }
    .lazy.dropFirst().compactMap(listed)
  }

  /// What a gesture at `point` may be meant for, seen through the click shield.
  static func underPointer(at point: CGPoint) -> WindowsUnderPointer {
    WindowsUnderPointer(
      windows(at: point), ownProcessID: getpid(), ignoring: ClickShield.windowIDs)
  }

  /// Whose window it is, and where; nil if it has closed since. Needs no
  /// Screen Recording permission: names and contents are not read.
  private static func listed(_ number: Int) -> ListedWindow? {
    guard let id = CGWindowID(exactly: number),
      let entry =
        (CGWindowListCopyWindowInfo([.optionIncludingWindow], id) as? [[String: Any]])?.first,
      let layer = entry[kCGWindowLayer as String] as? Int,
      let processID = entry[kCGWindowOwnerPID as String] as? pid_t,
      let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary,
      let bounds = CGRect(dictionaryRepresentation: boundsDictionary)
    else { return nil }
    return ListedWindow(id: id, processID: processID, layer: layer, bounds: bounds)
  }
}
