import PoltergeistCore
import Testing

@testable import Poltergeist

@MainActor
@Suite struct DisplayNamesTests {
  @Test func aTitleShowsKeyCapsAndSaysWhenThereIsAPress() {
    let move = WindowGesture(operation: .move, modifiers: [.fn, .control])
    #expect(move.title == "Move with fn ⌃")
    let held = WindowGesture(operation: .resize, modifiers: [.option, .shift], press: .held)
    #expect(held.title == "Resize with ⌥ ⇧ and a press")
    #expect(
      WindowGesture(operation: .nativeMove, modifiers: []).title
        == "macOS built-in move with ⌃ ⌘ and a press")
    #expect(WindowGesture(operation: .move, modifiers: []).title == "Move — no keys chosen")
  }

  @Test func theSpokenTitleNamesTheKeys() {
    let resize = WindowGesture(operation: .resize, modifiers: [.fn, .control, .option])
    #expect(resize.spokenTitle == "Resize with fn control option")
  }

  @Test func thePermissionButtonAsksOnceThenLeadsToSystemSettings() {
    let state = SettingsViewState()
    #expect(state.permissionAction(isTrusted: false) == .request)
    #expect(state.permissionAction(isTrusted: true) == .openSettings)
    state.hasRequestedAccess = true
    #expect(state.permissionAction(isTrusted: false) == .openSettings)
  }
}
