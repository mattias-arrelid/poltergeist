import AppKit
import Observation

// The kit (this folder) is what the windows are declared with: AppKit views
// that keep themselves in step with `@Observable` models. Nothing is
// diffed and nothing is rebuilt: a view is made once, and each closure
// given to `observe` runs again when something it read has changed, and
// only then.

extension NSObjectProtocol where Self: NSView {
  /// Runs `update` now, and again after anything it read of an
  /// `@Observable` object has changed, for as long as the view lives.
  ///
  /// The view is handed to `update` rather than captured by it, so that
  /// the model does not keep the view alive.
  @MainActor
  @discardableResult
  func observe(_ update: @escaping @MainActor (Self) -> Void) -> Self {
    Tracker(owner: self) { view in
      if let view = view as? Self { update(view) }
    }.run()
    return self
  }
}

/// One `observe`: kept alive by the change it waits for, not by its view.
/// Changes made together are followed once, on the next turn of the main
/// queue, as only the first of them is waited for.
@MainActor
private final class Tracker {
  private weak var owner: NSView?
  private let update: @MainActor (NSView) -> Void

  init(owner: NSView, update: @escaping @MainActor (NSView) -> Void) {
    self.owner = owner
    self.update = update
  }

  func run() {
    guard let owner else { return }
    withObservationTracking {
      update(owner)
    } onChange: {
      // Called before the change is made, on the thread that makes it.
      Task { @MainActor in self.run() }
    }
  }
}

/// A value of the model's, as a control reads and writes it.
@MainActor
struct Bound<Value> {
  let get: @MainActor () -> Value
  let set: @MainActor (Value) -> Void

  init(get: @escaping @MainActor () -> Value, set: @escaping @MainActor (Value) -> Void) {
    self.get = get
    self.set = set
  }
}
