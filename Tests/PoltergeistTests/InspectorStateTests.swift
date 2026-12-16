import CoreGraphics
import Foundation
import PoltergeistCore
import Testing

@testable import Poltergeist

@MainActor
@Suite struct InspectorStateTests {
  private func session(asked: CGRect, took: CGRect?) -> SessionSnapshot {
    let start = CGRect(x: 100, y: 100, width: 400, height: 300)
    return SessionSnapshot(
      gesture: WindowGesture(operation: .resize, modifiers: [.fn]),
      window: WindowInfo(
        processID: 1234, bundleIdentifier: nil, applicationName: "Editor", title: nil,
        windowID: nil, frame: start, canMove: true, canResize: true, isFullScreen: false,
        lookup: .hitTest),
      corner: .bottomRight, startFrame: start, startPointer: CGPoint(x: 490, y: 390),
      pointer: CGPoint(x: 690, y: 390), targetFrame: asked, actualFrame: took)
  }

  /// An application that refuses the size asked for is drawn at the size it
  /// took, as the Got row says.
  @Test func theDiagramDrawsTheFrameTheApplicationTook() {
    let state = InspectorState()
    let asked = CGRect(x: 100, y: 100, width: 600, height: 300)
    let took = CGRect(x: 100, y: 100, width: 500, height: 300)
    state.receive(.session(session(asked: asked, took: took)))
    let expected = GestureScene.live(
      gesture: WindowGesture(operation: .resize, modifiers: [.fn]), corner: .bottomRight,
      start: CGRect(x: 100, y: 100, width: 400, height: 300), frame: took,
      pointer: CGPoint(x: 690, y: 390), screen: nil)
    #expect(state.diagram == .scene(expected))

    state.receive(.session(session(asked: asked, took: nil)))
    guard case .scene(let unread) = state.diagram else {
      Issue.record("not live")
      return
    }
    #expect(unread.window.width > expected.window.width)  // not read back: what was asked
  }

  @Test func theLastGesturesDemoStartsWhenItEnded() {
    let state = InspectorState()
    state.now = Clock().read
    #expect(state.diagram == .scene(.idle))
    let frame = CGRect(x: 100, y: 100, width: 400, height: 300)
    state.receive(.session(session(asked: frame, took: frame)))
    let before = state.now()
    state.receive(.session(nil))
    guard case .demo(let demo, let since) = state.diagram else {
      Issue.record("no demo after the gesture")
      return
    }
    #expect(demo.gesture.operation == .resize)
    #expect(since >= before)
    // Opened later: from the beginning again, not halfway through.
    state.setVisible(true)
    guard case .demo(_, let opened) = state.diagram else { return }
    #expect(opened > since)
    state.setVisible(false)
  }

  /// Off at every launch, and must stay so: with it on, the inspector asks
  /// every application the pointer passes, which lists them all as controlled
  /// by Poltergeist and, under a grant for chosen apps, asks apps not chosen.
  @Test func askItsAppIsOffAtLaunch() {
    #expect(InspectorState().asksApplications == false)
  }

  @Test func errorsLoggedWhileTheWindowIsClosedAreCounted() {
    let state = InspectorState()
    state.append("a command failed", level: .error)
    state.append("an ordinary line")
    #expect(state.unseenErrors == 1)
  }

  /// A warning is for knowing, not fixing: kept and marked, but no reason
  /// for the warning sign on the menu bar icon.
  @Test func warningsAreKeptAndMarkedButNotCountedAsErrors() {
    let state = InspectorState()
    state.append("could not move the TextEdit window", level: .warning)
    #expect(state.unseenErrors == 0)
    #expect(state.log.map(\.level) == [.warning])
    #expect(state.logText.hasSuffix("  WARNING  could not move the TextEdit window"))
  }

  @Test func openingTheWindowMarksTheErrorsAsSeen() {
    let state = InspectorState()
    state.append("a command failed", level: .error)
    state.setVisible(true)
    defer { state.setVisible(false) }
    #expect(state.unseenErrors == 0)
    // Seen as it happens: nothing to warn about.
    state.append("another one failed", level: .error)
    #expect(state.unseenErrors == 0)
    #expect(state.log.count == 2)
  }

  @Test func errorsOnlyShowsAndClearsJustTheErrors() {
    let state = InspectorState()
    state.append("begin move")
    state.append("a command failed", level: .error)
    state.showsOnlyErrors = true
    #expect(state.shownLog.map(\.text) == ["a command failed"])
    state.clearShownLog()
    #expect(state.log.map(\.text) == ["begin move"])
    state.showsOnlyErrors = false
    state.clearShownLog()
    #expect(state.log.isEmpty)
  }

  @Test func theLogKeepsOnlyTheLatestLines() {
    let state = InspectorState()
    // Past the slack of 200, it is cut back to the latest 2000.
    for number in 0..<2201 { state.append("line \(number)") }
    #expect(state.log.count == 2000)
    #expect(state.log.first?.text == "line 201")
    #expect(state.log.last?.text == "line 2200")
    // Lines keep their identity when older ones are dropped.
    #expect(Set(state.log.map(\.id)).count == 2000)
  }

  @Test func theLogMayRunOverByTheSlackBeforeItIsCut() {
    let state = InspectorState()
    for number in 0..<2200 { state.append("line \(number)") }
    #expect(state.log.count == 2200)
  }

  @Test func aBatchIsAddedInOrder() {
    let state = InspectorState()
    let incoming = IncomingLines()
    #expect(incoming.add("first", level: .info))
    #expect(!incoming.add("second", level: .error))
    state.append(incoming.takeAll())
    #expect(state.log.map(\.text) == ["first", "second"])
    #expect(state.unseenErrors == 1)
    #expect(incoming.takeAll().isEmpty)
  }

  @Test func theCopiedLogNamesTheBuildAndMarksErrors() {
    let state = InspectorState()
    state.append("a command failed", level: .error)
    let text = state.logText
    #expect(text.hasPrefix("Poltergeist "))
    #expect(text.contains("ERROR  a command failed"))
  }
}
