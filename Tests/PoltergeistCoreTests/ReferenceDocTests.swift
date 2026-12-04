import CoreGraphics
import Foundation
import Testing

@testable import PoltergeistCore

/// `docs/reference.md` documents the preferences and the signals, which are
/// a public interface. Its tables are read here and held to the code: a key,
/// field, value or variable added, renamed or dropped in one and not the
/// other fails.
@Suite struct ReferenceDocTests {
  private static let reference: String = {
    let root = URL(filePath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let url = root.appending(path: "docs/reference.md")
    return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
  }()

  /// The rows of the table whose header row starts with `firstHeader`, as
  /// cells; empty if there is no such table.
  private static func table(_ firstHeader: String) -> [[String]] {
    let lines = reference.split(separator: "\n", omittingEmptySubsequences: false)
    guard
      let header = lines.firstIndex(where: {
        $0.hasPrefix("|") && cells($0).first == firstHeader
      })
    else { return [] }
    return lines[(header + 2)...].prefix { $0.hasPrefix("|") }.map(cells)
  }

  private static func cells(_ line: Substring) -> [String] {
    line.split(separator: "|", omittingEmptySubsequences: false).dropFirst().dropLast()
      .map { $0.trimmingCharacters(in: .whitespaces) }
  }

  /// The `code spans` in a cell: `` `x`, `y` `` gives x and y.
  private static func codeSpans(_ cell: String) -> Set<String> {
    let parts = cell.split(separator: "`", omittingEmptySubsequences: false)
    return Set(stride(from: 1, to: parts.count, by: 2).map { String(parts[$0]) })
  }

  /// A gesture with every option away from its default, so that
  /// `preferenceValue` writes every field there is.
  private static let everyField = WindowGesture(
    isEnabled: false, operation: .resize, modifiers: [.fn], resizeFromNearestCorner: true,
    resizeMode: .symmetric, press: .held,
    bringsToFront: !WindowGesture.bringsToFrontByDefault(.held),
    commands: [GestureCommand(on: .begin, run: "true")])

  private static let event = GestureEvent(
    phase: .begin, gesture: everyField, frame: CGRect(x: 1, y: 2, width: 3, height: 4),
    processID: 1234, bundleIdentifier: "com.example.app", windowID: 5678,
    windowTitle: "Title")

  @Test func theDocumentIsThere() {
    #expect(!Self.reference.isEmpty)
  }

  @Test func everyPreferenceKeyIsDocumented() {
    let documented = Set(Self.table("Key").map { $0[0] }.flatMap(Self.codeSpans))
    #expect(documented == Set(PreferenceKey.allCases.map(\.rawValue)))
  }

  @Test func everyGestureFieldIsDocumented() {
    let documented = Set(Self.table("Field").map { $0[0] }.flatMap(Self.codeSpans))
    #expect(documented == Set(Self.everyField.preferenceValue.keys))
  }

  /// Each choice field lists every value it takes, and no other.
  @Test func everyValueOfAChoiceIsDocumented() throws {
    let rows = Dictionary(
      Self.table("Field").map { (Self.codeSpans($0[0]).first ?? "", Self.codeSpans($0[2])) },
      uniquingKeysWith: { first, _ in first })
    #expect(rows["operation"] == Set(WindowGesture.Operation.allCases.map(\.rawValue)))
    #expect(rows["press"] == Set(Press.allCases.map(\.rawValue)))
    #expect(rows["resizeMode"] == Set(ResizeMode.allCases.map(\.rawValue)))
  }

  @Test func everyNotificationFieldIsDocumented() {
    let documented = Set(
      Self.table("Notification `userInfo`").map { $0[0] }.flatMap(Self.codeSpans))
    #expect(documented == Set(Self.event.notificationFields.keys))
  }

  /// Every variable is named, or stands in a row that says "…" for the
  /// rest of its fields (`POLTERGEIST_X, …` for the frame); and every
  /// variable named is one the commands get.
  @Test func everyEnvironmentVariableIsDocumented() {
    let rows = Self.table("Notification `userInfo`")
    let named = Set(rows.map { $0[1] }.flatMap(Self.codeSpans))
    let elided = Set(
      rows.filter { $0[1].contains("…") }.map { $0[0] }.flatMap(Self.codeSpans)
        .map { "POLTERGEIST_" + GestureEvent.screamingSnakeCase($0) })
    let environment = Set(Self.event.environment.keys)
    #expect(named.isSubset(of: environment))
    #expect(environment.subtracting(named).subtracting(elided).isEmpty)
  }
}
