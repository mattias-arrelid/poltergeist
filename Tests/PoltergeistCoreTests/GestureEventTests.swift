import CoreGraphics
import Testing

@testable import PoltergeistCore

@Suite struct GestureEventTests {
  let gesture = WindowGesture(operation: .move, modifiers: [.fn, .shift])

  @Test func fieldsDescribeTheGesture() {
    let event = GestureEvent(
      phase: .begin, gesture: gesture,
      frame: CGRect(x: 10.4, y: 20.6, width: 800, height: 600),
      processID: 123, bundleIdentifier: "com.example.app", windowID: 4567, windowTitle: "Doc")
    #expect(
      event.fields == [
        "phase": "begin", "operation": "move",
        "modifiers": "fn+shift", "pid": "123", "x": "10", "y": "21",
        "width": "800", "height": "600", "bundleID": "com.example.app",
        "windowID": "4567", "windowTitle": "Doc",
      ])
  }

  @Test func notificationLeavesOutTheWindowTitle() {
    var event = GestureEvent(
      phase: .begin, gesture: gesture,
      frame: CGRect(x: 10, y: 20, width: 800, height: 600),
      processID: 123, bundleIdentifier: "com.example.app", windowID: 4567, windowTitle: "Doc")
    let expected = [
      "phase": "begin", "operation": "move",
      "modifiers": "fn+shift", "pid": "123", "x": "10", "y": "20",
      "width": "800", "height": "600", "bundleID": "com.example.app",
      "windowID": "4567",
    ]
    #expect(event.notificationFields == expected)
    event.windowTitle = nil
    #expect(event.notificationFields == expected)
    #expect(event.fields == expected)
  }

  @Test func environmentUsesPrefixedSnakeCase() {
    let event = GestureEvent(
      phase: .end, gesture: gesture, frame: .zero, processID: 1,
      bundleIdentifier: "com.example.app", windowID: 9, windowTitle: "T")
    let environment = event.environment
    #expect(environment["POLTERGEIST_PHASE"] == "end")
    #expect(environment["POLTERGEIST_MODIFIERS"] == "fn+shift")
    #expect(environment["POLTERGEIST_WINDOW_ID"] == "9")
    #expect(environment["POLTERGEIST_BUNDLE_ID"] == "com.example.app")
    #expect(environment["POLTERGEIST_WINDOW_TITLE"] == "T")
    #expect(environment["POLTERGEIST_PID"] == "1")
  }

  @Test func omitsUnknownValues() {
    let event = GestureEvent(phase: .begin, gesture: gesture, frame: .zero, processID: 1)
    #expect(event.fields["windowID"] == nil)
    #expect(event.environment["POLTERGEIST_WINDOW_ID"] == nil)
    #expect(event.environment["POLTERGEIST_BUNDLE_ID"] == nil)
  }
}
