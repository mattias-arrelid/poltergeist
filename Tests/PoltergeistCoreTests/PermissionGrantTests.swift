import Testing

@testable import PoltergeistCore

@Suite struct PermissionGrantTests {
  let older = PermissionPane.deviceControlAndDataAccess
  let newer = PermissionPane.systemAndAppProtectionOverride

  @Test func tccdsYesIsEveryApp() {
    for pane in [older, newer] {
      #expect(PermissionGrant(isAllowedForAll: true, isListed: true, pane: pane) == .all)
    }
  }

  /// On 27.3 the list has no switch: listed and refused is a grant for
  /// chosen apps (measured, 26C62).
  @Test func listedButRefusedIsChosenAppsFrom27Point3() {
    #expect(PermissionGrant(isAllowedForAll: false, isListed: true, pane: newer) == .chosenApps)
    #expect(PermissionGrant(isAllowedForAll: false, isListed: true, pane: older) == .none)
  }

  @Test func notListedIsNone() {
    for listed in [false, nil] as [Bool?] {
      #expect(PermissionGrant(isAllowedForAll: false, isListed: listed, pane: newer) == .none)
    }
  }

  @Test func onlyNoneAsksNoOne() {
    #expect(!PermissionGrant.none.mayAsk)
    #expect(PermissionGrant.chosenApps.mayAsk)
    #expect(PermissionGrant.all.mayAsk)
  }
}

@Suite struct ChosenAppsOfferTests {
  @Test func nothingWhileTheGestureIsOn() {
    var offer = ChosenAppsOffer()
    offer.refused("com.example.term")
    #expect(offer.take(isQuiet: false) == nil)
    #expect(offer.take(isQuiet: true) == .ask("com.example.term"))
    #expect(offer.take(isQuiet: true) == nil)
  }

  /// macOS's own prompt, for an app set to Ask First, comes at the first
  /// refusal; settings only at the second, once per launch.
  @Test func settingsOpensAtTheSecondRefusalOnTheSameApp() {
    var offer = ChosenAppsOffer()
    offer.refused("com.example.term")
    #expect(offer.take(isQuiet: true) == .ask("com.example.term"))
    offer.refused("com.example.editor")
    #expect(offer.take(isQuiet: true) == .ask("com.example.editor"))
    offer.refused("com.example.term")
    #expect(offer.take(isQuiet: true) == .askAndOffer("com.example.term"))
    offer.refused("com.example.term")
    #expect(offer.take(isQuiet: true) == .ask("com.example.term"))
  }

  @Test func theLastRefusalIsTheOneActedOn() {
    var offer = ChosenAppsOffer()
    offer.refused("com.example.term")
    offer.refused("com.example.editor")
    #expect(offer.take(isQuiet: true) == .ask("com.example.editor"))
  }
}

@Suite struct VirtualPressUnderChosenAppsTests {
  let virtual = WindowGesture(operation: .resize, modifiers: [.control, .command], press: .virtual)
  let held = WindowGesture(operation: .move, modifiers: [.control, .command], press: .held)

  @Test func onlyAGrantForEveryAppLetsTheVirtualPressArrive() {
    #expect(PermissionGrant.all.virtualPressArrives)
    #expect(!PermissionGrant.chosenApps.virtualPressArrives)
  }

  /// Waiting for a press macOS drops did nothing; without it the window
  /// still resizes.
  @Test func aVirtualPressThatCannotArriveIsLeftOut() {
    let runnable = WindowGesture.runnable([virtual, held], virtualPressArrives: false)
    #expect(runnable[0].press == .none)
    #expect(runnable[0].operation == .resize)
    #expect(runnable[1] == held)
    #expect(WindowGesture.runnable([virtual], virtualPressArrives: true) == [virtual])
  }

  @Test func theGestureSaysSoAndWhereToSettleIt() {
    let warnings = GestureWarning.of(
      virtual, hasClash: false, isNativeDragOn: false, virtualPressArrives: false)
    #expect(warnings == [.virtualPressNeedsAllApps])
    #expect(warnings[0].wantsAllApps)
    #expect(
      GestureWarning.of(held, hasClash: false, isNativeDragOn: false, virtualPressArrives: false)
        .isEmpty)
  }
}
