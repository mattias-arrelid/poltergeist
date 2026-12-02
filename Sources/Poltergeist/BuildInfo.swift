import Foundation

/// Which build this is, for bug reports.
enum BuildInfo {
  /// The marketing version, e.g. `0.1.0`.
  static let version =
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    ?? "development"

  /// The git commit the app was built from, with `-dirty` appended when the
  /// working tree had uncommitted changes. Written into Info.plist by
  /// `scripts/dev.py bundle`; absent when run outside an app bundle.
  static let commit = Bundle.main.object(forInfoDictionaryKey: "PoltergeistCommit") as? String

  /// `0.1.0 (e4215b9)`.
  static let summary = commit.map { "\(version) (\($0))" } ?? version
}
