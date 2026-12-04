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

  @Test func afterAskingOnceThePermissionButtonLeadsToSystemSettings() {
    let state = SettingsViewState()
    #expect(state.permissionStep(isGranted: true) == .openSettings)
    #expect(state.permissionStep(isGranted: false) != .openSettings)
    state.hasRequestedAccess = true
    #expect(state.permissionStep(isGranted: false) == .openSettings)
  }

  @Test func theIconSaysWhichListToDragItInto() {
    #expect(
      PermissionPane.deviceControlAndDataAccess.dragInstruction
        == "If Poltergeist is not in the Device Control and Data Access list in System Settings, "
        + "drag this icon into it.")
    #expect(
      PermissionPane.systemAndAppProtectionOverride.dragHint
        == "Drag into the System & App Protection Override list in System Settings")
  }
}
