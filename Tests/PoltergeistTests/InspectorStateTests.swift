import Testing

@testable import Poltergeist

@MainActor
@Suite struct InspectorStateTests {
  @Test func errorsLoggedWhileTheWindowIsClosedAreCounted() {
    let state = InspectorState()
    state.append("a command failed", isError: true)
    state.append("an ordinary line")
    #expect(state.unseenErrors == 1)
  }

  @Test func openingTheWindowMarksTheErrorsAsSeen() {
    let state = InspectorState()
    state.append("a command failed", isError: true)
    state.setVisible(true)
    defer { state.setVisible(false) }
    #expect(state.unseenErrors == 0)
    // Seen as it happens: nothing to warn about.
    state.append("another one failed", isError: true)
    #expect(state.unseenErrors == 0)
    #expect(state.log.count == 2)
  }

  @Test func errorsOnlyShowsAndClearsJustTheErrors() {
    let state = InspectorState()
    state.append("begin move")
    state.append("a command failed", isError: true)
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
    for number in 0..<2100 { state.append("line \(number)") }
    #expect(state.log.count == 2000)
    #expect(state.log.first?.text == "line 100")
    #expect(state.log.last?.text == "line 2099")
    // Lines keep their identity when older ones are dropped.
    #expect(Set(state.log.map(\.id)).count == 2000)
  }

  @Test func theCopiedLogNamesTheBuildAndMarksErrors() {
    let state = InspectorState()
    state.append("a command failed", isError: true)
    let text = state.logText
    #expect(text.hasPrefix("Poltergeist "))
    #expect(text.contains("ERROR  a command failed"))
  }
}
