import CoreGraphics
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

  @Test func whereTheListCannotBeReadAskingOnceLeadsToSystemSettings() {
    let state = SettingsViewState()
    #expect(state.permissionStep(isGranted: true, isListed: nil) == .openSettings)
    #expect(state.permissionStep(isGranted: false, isListed: nil) != .openSettings)
    state.hasRequestedAccess = true
    #expect(state.permissionStep(isGranted: false, isListed: nil) == .openSettings)
    // Where it can be read, the list decides.
    #expect(state.permissionStep(isGranted: false, isListed: false) != .openSettings)
  }

  @Test func everyModifierHasAKeyCap() {
    for entry in ModifierSet.ordered {
      #expect(ModifierSet.keyCaps[entry.modifier] != nil, "\(entry.name)")
    }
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

  // MARK: Gesture summary and caption

  /// The UI rule: a summary states every option, defaults included.
  @Test func aSummaryStatesEveryOptionDefaultsIncluded() {
    #expect(
      WindowGesture(operation: .move, modifiers: [.fn]).summary
        == "Moves the window under the pointer · no press · not brought to front")
    #expect(
      WindowGesture(
        operation: .resize, modifiers: [.fn], resizeFromNearestCorner: true,
        resizeMode: .symmetric, press: .virtual
      ).summary
        == "Resizes from the nearest corner, around the center · virtual press · brings to front")
    #expect(
      WindowGesture(operation: .resize, modifiers: [.fn]).summary
        == "Resizes from the bottom-right corner, freely · no press · not brought to front")
  }

  @Test func aNativeMoveSummaryHasNoOptionsMacOSDecides() {
    #expect(
      WindowGesture(operation: .nativeMove, modifiers: []).summary
        == "macOS moves the window while you drag it")
  }

  @Test func aSummaryCountsOnlyCommandsWithSomethingToRun() {
    let gesture = WindowGesture(
      operation: .move, modifiers: [.fn],
      commands: [GestureCommand(on: .begin, run: "true"), GestureCommand(on: .end, run: "")])
    #expect(gesture.summary.hasSuffix(" · runs 1 command"))
  }

  @Test func theCaptionSaysWhetherBeginCommandsAreWaitedFor() {
    #expect(
      WindowGesture(operation: .move, modifiers: [.fn]).caption.contains(
        "finish before the window starts following the pointer"))
    #expect(
      WindowGesture(operation: .nativeMove, modifiers: []).caption.contains(
        "macOS does not wait for them"))
    // The whole sentence: a moved string once lost its last word.
    #expect(
      WindowGesture(operation: .nativeMove, modifiers: []).caption.hasPrefix(
        "macOS moves the window: hold ⌃⌘, press and hold anywhere in a window, and drag. "
          + "Poltergeist announces the drag's begin and end like any other gesture.\n\n"))
  }

  @Test func theCaptionExplainsAPressOnlyWhereThereIsOne() {
    #expect(!WindowGesture(operation: .move, modifiers: [.fn]).caption.contains("Press:"))
    #expect(
      WindowGesture(operation: .move, modifiers: [.fn], press: .held).caption.contains(
        "You press and hold yourself"))
  }

  // MARK: Inspector

  @Test func theStateRowFollowsTheGesture() {
    let move = WindowGesture(operation: .move, modifiers: [.fn])
    #expect(InspectorText.state(active: nil, selected: nil, hasSession: false) == "idle")
    #expect(
      InspectorText.state(active: nil, selected: move, hasSession: false)
        == "armed — waiting for pointer movement")
    #expect(
      InspectorText.state(active: move, selected: move, hasSession: false)
        == "move requested, no usable window")
    #expect(InspectorText.state(active: move, selected: move, hasSession: true) == "moving")
  }

  /// A missing permission's tooltip says what does not work and where to
  /// allow it; one that is there says what it gives.
  @Test func thePermissionTooltipsSayWhatIsLostAndWhereToAllowIt() {
    let pane = PermissionPane.deviceControlAndDataAccess
    for missing in [
      InspectorText.permissionHelp(isGranted: false, pane: pane),
      InspectorText.postEventsHelp(isAllowed: false, pane: pane),
    ] {
      #expect(missing.hasPrefix("Not allowed. "))
      #expect(missing.hasSuffix("System Settings → \(pane.path)."))
    }
    #expect(
      InspectorText.inputMonitoringHelp(isAllowed: false).contains(
        "Privacy & Security → Input Monitoring"))
    #expect(InspectorText.permissionHelp(isGranted: true, pane: pane).hasPrefix("Allowed. "))
    #expect(InspectorText.postEventsHelp(isAllowed: true, pane: pane).hasPrefix("Allowed. "))
    #expect(InspectorText.inputMonitoringHelp(isAllowed: true).hasPrefix("Allowed. "))
  }

  private func window(
    name: String? = "Editor", fullScreen: Bool = false, canMove: Bool = true,
    canResize: Bool = true
  ) -> WindowInfo {
    WindowInfo(
      processID: 1234, bundleIdentifier: name.map { _ in "com.example.editor" },
      applicationName: name, title: nil, windowID: nil, frame: .zero, canMove: canMove,
      canResize: canResize, isFullScreen: fullScreen, lookup: .hitTest)
  }

  @Test func theApplicationIsNamedOrElseItsProcess() {
    #expect(window().applicationDescription == "Editor (com.example.editor)")
    #expect(window(name: nil).applicationDescription == "pid 1234")
  }

  @Test func whatAWindowAllows() {
    #expect(window().capabilities == "move, resize")
    #expect(window(canResize: false).capabilities == "move")
    #expect(window(canMove: false, canResize: false).capabilities == "nothing — fixed window")
    #expect(window(fullScreen: true).capabilities == "nothing — full screen")
  }

  @Test func aRefusedSizeIsSaid() {
    let asked = CGRect(x: 10, y: 20, width: 300, height: 200)
    var session = SessionSnapshot(
      gesture: WindowGesture(operation: .resize, modifiers: [.fn]), window: window(),
      corner: .bottomRight, startFrame: asked, startPointer: .zero,
      pointer: CGPoint(x: 5.4, y: -3.6), targetFrame: asked, actualFrame: nil)
    #expect(session.actualDescription == nil)
    #expect(session.pointerDelta == "5, -4")
    session.actualFrame = asked
    #expect(session.actualDescription == "10, 20  300×200")
    session.actualFrame = CGRect(x: 10, y: 20, width: 320, height: 200)
    #expect(session.actualDescription == "10, 20  320×200  (size refused)")
  }
}
