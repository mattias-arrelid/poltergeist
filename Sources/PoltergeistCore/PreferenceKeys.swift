/// Keys in the `com.arrelid.poltergeist` defaults domain. These names are the
/// public `defaults write` interface — renaming one is a breaking change.
public enum PreferenceKey: String, CaseIterable, Sendable {
  /// Bool, default `true`. Master switch.
  case enabled
  /// Array of dictionaries, see `WindowGesture`. Default: a move and a resize gesture.
  case gestures
  /// Bool, default `true`. Show the menu bar icon.
  case showMenuBarIcon
  /// Bool, default `false`. While a Poltergeist window is open, appear in the
  /// Dock and the ⌘-Tab switcher like a regular app.
  case showInDock
}
