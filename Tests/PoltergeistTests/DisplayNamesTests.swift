import CoreGraphics
import Foundation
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

  @Test func theDiagramsTooltipNamesOnlyTheMarksItHas() {
    let row =
      "Keys, Press, Commands: grey where this gesture uses one; filled while held, "
      + "or as its commands start."
    let move = WindowGesture(operation: .move, modifiers: [.fn, .control], press: .virtual)
    #expect(
      GestureDiagramContent.demo(GestureDemo(gesture: move), since: .now).legend
        == row + "\nDashed circle under the pointer: the press Poltergeist holds for you.")

    let resize = WindowGesture(operation: .resize, modifiers: [.fn], resizeMode: .symmetric)
    let legend = GestureDiagramContent.demo(GestureDemo(gesture: resize), since: .now).legend
    #expect(legend.contains("Filled dot: the corner that follows the pointer."))
    #expect(legend.contains("Ring: the center, which stays in place."))
    #expect(!legend.contains("circle under the pointer"))
    #expect(!legend.contains("outline"))

    let live = GestureScene.live(
      gesture: WindowGesture(operation: .move, modifiers: [.fn]), corner: nil,
      start: CGRect(x: 0, y: 0, width: 300, height: 200),
      frame: CGRect(x: 50, y: 0, width: 300, height: 200), pointer: CGPoint(x: 60, y: 10),
      screen: CGRect(x: 0, y: 0, width: 1728, height: 1117))
    #expect(GestureDiagramContent.scene(live).legend.contains("the screen the window began on"))
    #expect(GestureDiagramContent.scene(.idle).legend == "No gesture yet.")
  }

  @Test func theSpokenTitleNamesTheKeys() {
    let resize = WindowGesture(operation: .resize, modifiers: [.fn, .control, .option])
    #expect(resize.spokenTitle == "Resize with fn control option")
  }

  @Test func aClashIsSaidTheSameOnEveryGestureInIt() {
    #expect(
      GestureWarning.clash.message(clashesWith: ["Resize with fn", "Move with fn"])
        == "Same keys as “Resize with fn” and “Move with fn”. Only the first of them in the "
        + "list will fire.")
  }

  @Test func everyModifierHasAKeyCap() {
    for entry in ModifierSet.ordered {
      #expect(ModifierSet.keyCaps[entry.modifier] != nil, "\(entry.name)")
    }
  }

  /// Without the permission the row leads with what that costs; where
  /// macOS shows no dialog (27.3), it says how to add Poltergeist in the pane.
  @Test func withoutThePermissionTheRowSaysNothingWorksAndHowToGiveIt() {
    let newer = PermissionPane.systemAndAppProtectionOverride
      .missingExplanation(for: .askAndOpenSettings)
    #expect(newer.hasPrefix("Gestures will not work at all until you give "))
    #expect(newer.contains("Click Open System Settings above"))
    #expect(newer.contains("then + under the list"))
    #expect(newer.contains("Recently Requested"))
  }

  /// The row names the button as it is labelled.
  @Test func beforeThePaneIsRenamedTheRowFollowsTheButton() {
    let older = PermissionPane.deviceControlAndDataAccess
    #expect(older.missingExplanation(for: .ask).contains("Click Request Access… above"))
    #expect(
      older.missingExplanation(for: .openSettings).contains("Click Open System Settings above"))
  }

  // MARK: Gesture summary and descriptions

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

  @Test func theCommandsRowSaysWhetherBeginCommandsAreWaitedFor() {
    #expect(
      WindowGesture(operation: .move, modifiers: [.fn]).commandsDescription.hasSuffix(
        "Those on begin finish before the window starts following the pointer."))
    // The whole sentence: a moved string once lost its last word.
    #expect(
      WindowGesture(operation: .nativeMove, modifiers: []).commandsDescription
        == "Run in order through /bin/sh, with the window in $POLTERGEIST_WINDOW_ID, "
        + "$POLTERGEIST_PID, … Those on begin run as the drag starts; macOS does not wait "
        + "for them.")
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
      InspectorText.permissionHelp(grant: .none, pane: pane),
      InspectorText.postEventsHelp(isAllowed: false, grant: .none, pane: pane),
    ] {
      #expect(missing.hasPrefix("Not allowed. "))
      #expect(missing.hasSuffix("System Settings → \(pane.path)."))
    }
    #expect(InspectorText.permissionHelp(grant: .all, pane: pane).hasPrefix("Allowed. "))
    let newer = PermissionPane.systemAndAppProtectionOverride
    let chosen = InspectorText.permissionHelp(grant: .chosenApps, pane: newer)
    #expect(chosen.hasPrefix("Chosen apps only. "))
    #expect(chosen.contains("System Settings → \(newer.path)"))
    #expect(
      InspectorText.postEventsHelp(isAllowed: true, grant: .all, pane: pane).hasPrefix("Allowed. "))
  }

  private func window(
    name: String? = "Editor", fullScreen: Bool = false, canMove: Bool = true,
    canResize: Bool = true, lookup: AXWindow.Lookup = .hitTest
  ) -> WindowInfo {
    WindowInfo(
      processID: 1234, bundleIdentifier: name.map { _ in "com.example.editor" },
      applicationName: name, title: nil, windowID: nil, frame: .zero, canMove: canMove,
      canResize: canResize, isFullScreen: fullScreen, lookup: lookup)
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

  /// Read from the window list alone, a window's abilities are not known,
  /// and the row does not say "nothing".
  @Test func whatAWindowAllowsIsNotGuessedWithoutAsking() {
    let listed = window(canMove: false, canResize: false, lookup: .windowListOnly)
    #expect(listed.capabilities == "— its application not asked")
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
