import Foundation
import PoltergeistCore
import Testing

@testable import Poltergeist

@MainActor
@Suite struct SettingsViewStateTests {
  @Test func afterAskingOnceThePermissionButtonLeadsToSystemSettings() {
    let state = SettingsViewState()
    #expect(state.permissionStep(isGranted: true, isListed: nil) == .openSettings)
    #expect(state.permissionStep(isGranted: false, isListed: nil) != .openSettings)
    state.hasRequestedAccess = true
    // Where tccd cannot say whether Poltergeist is in the list.
    #expect(state.permissionStep(isGranted: false, isListed: nil) == .openSettings)
  }

  /// A gesture's preview plays from when it was selected, and again from
  /// the beginning when it is selected again.
  @Test func aPreviewStartsWhenItsGestureIsSelected() {
    let state = SettingsViewState()
    state.now = Clock().read
    let first = UUID()
    state.selection = first
    let opened = state.previewSince
    #expect(opened > .distantPast)
    // The window or the tab opened again: from the beginning.
    state.restartPreview()
    #expect(state.previewSince > opened)
    let reopened = state.previewSince
    state.selection = first
    #expect(state.previewSince == reopened)
    state.selection = UUID()
    state.selection = first
    let reselected = state.previewSince
    #expect(reselected > reopened)
    // Switched on again: from the beginning. Another gesture's switch, or
    // switching off, leaves it be.
    state.gestureSwitched(UUID(), on: true)
    state.gestureSwitched(first, on: false)
    #expect(state.previewSince == reselected)
    state.gestureSwitched(first, on: true)
    #expect(state.previewSince > reselected)
  }

  @Test func deletingAGestureSelectsTheOneAfterItOrElseBefore() {
    let rows = (0..<3).map { _ in
      GestureRow(gesture: WindowGesture(operation: .move, modifiers: [.fn]))
    }
    #expect(SettingsViewState.selection(afterDeleting: rows[0].id, from: rows) == rows[1].id)
    #expect(SettingsViewState.selection(afterDeleting: rows[2].id, from: rows) == rows[1].id)
    #expect(SettingsViewState.selection(afterDeleting: rows[0].id, from: [rows[0]]) == nil)
  }

  /// A selected gesture rewritten away by `defaults write` hands the
  /// selection on; no selection, the user's choice, stays so.
  @Test func aSelectionThatIsGoneMovesToTheFirstGesture() {
    let rows = (0..<2).map { _ in
      GestureRow(gesture: WindowGesture(operation: .move, modifiers: [.fn]))
    }
    let state = SettingsViewState()
    state.selectFirstIfNone(of: rows)
    #expect(state.selection == rows[0].id)
    state.selection = UUID()
    state.keepSelection(in: rows)
    #expect(state.selection == rows[0].id)
    state.selection = nil
    state.keepSelection(in: rows)
    #expect(state.selection == nil)
  }
}

/// A clock a second later at every reading, so that "later" can be told.
@MainActor
final class Clock {
  private var time = Date(timeIntervalSinceReferenceDate: 0)
  func read() -> Date {
    time += 1
    return time
  }
}
