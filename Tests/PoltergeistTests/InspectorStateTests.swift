import Testing

@testable import Poltergeist

@MainActor
@Suite struct InspectorStateTests {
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
