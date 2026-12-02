import PoltergeistCore
import Testing

@testable import Poltergeist

@Suite struct SettingsReportTests {
  private func report(_ gestures: [WindowGesture], invalid: Int = 0) -> String {
    SettingsReport.text(
      enabled: true, showMenuBarIcon: true, showInDock: false, systemDrag: .notSet,
      gestures: gestures, invalidGestureCount: invalid)
  }

  @Test func listsThePreferencesThenTheGestures() {
    #expect(
      report(WindowGesture.defaults) == """
        enabled: true
        showMenuBarIcon: true
        showInDock: false
        macOS NSWindowShouldDragOnGesture: notSet
        gestures:
          move with fn+control
          resize with fn+control+option, bottom-right corner
        """)
  }

  @Test func saysWhichGesturesNeverFire() {
    let move = WindowGesture(operation: .move, modifiers: [.fn, .control])
    var disabled = WindowGesture(operation: .move, modifiers: [.option])
    disabled.isEnabled = false
    let lines = report([
      move, move, disabled, WindowGesture(operation: .move, modifiers: []),
    ]).split(separator: "\n").suffix(4)
    #expect(
      Array(lines) == [
        "  move with fn+control",
        "  move with fn+control  [never fires: same keys as gesture 1]",
        "  move with option  [disabled]",
        "  move with no keys  [never fires: no keys]",
      ])
  }

  @Test func listsCommandsAndCountsWhatCouldNotBeRead() {
    var move = WindowGesture(operation: .move, modifiers: [.fn])
    move.commands = [
      GestureCommand(on: .begin, run: "say hello"),
      GestureCommand(on: .end, run: ""),
    ]
    let text = report([move], invalid: 2)
    #expect(text.contains("    on begin: say hello\n    on end: (empty)\n"))
    #expect(text.hasSuffix("warning: 2 invalid gesture(s) ignored"))
  }
}
