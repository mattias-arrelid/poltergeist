import Foundation
import Testing

@testable import PoltergeistCore

/// Rows keep their identities through everything that can happen to the list.
@Suite struct GestureRowTests {
  private let move = WindowGesture(operation: .move, modifiers: [.fn, .control])
  private let resize = WindowGesture(operation: .resize, modifiers: [.fn, .option])
  private let begin = GestureCommand(on: .begin, run: "echo begin")
  private let end = GestureCommand(on: .end, run: "echo end")

  @Test func aRewrittenListKeepsTheRowsItStillHas() {
    let old = GestureRow.rows(for: [move, resize], keeping: [])
    let third = WindowGesture(operation: .move, modifiers: [.shift])
    let new = GestureRow.rows(for: [resize, third], keeping: old)
    #expect(new.map(\.gesture) == [resize, third])
    #expect(new[0].id == old[1].id)
    #expect(!old.map(\.id).contains(new[1].id))
  }

  @Test func anEditedGestureStaysTheSameRow() {
    let old = GestureRow.rows(for: [move, resize], keeping: [])
    var edited = resize
    edited.resizeMode = .symmetric
    let new = GestureRow.rows(for: [move, edited], keeping: old)
    #expect(new.map(\.id) == old.map(\.id))
  }

  @Test func commandsKeepTheirIdentitiesWhileOneIsTypedIn() {
    var row = GestureRow(
      gesture: WindowGesture(operation: .move, modifiers: [.fn], commands: [begin, end]))
    let ids = row.commandIDs
    row.gesture.commands[0].command = "echo begins"
    #expect(row.commandIDs == ids)
    row.gesture.commands.append(GestureCommand(on: .begin, run: ""))
    #expect(row.commandIDs.count == 3)
    #expect(Array(row.commandIDs.prefix(2)) == ids)
  }

  /// Two empty commands are equal, and yet it matters which one goes: the
  /// other may be the one being typed in.
  @Test func removingACommandRemovesThatOne() {
    let empty = GestureCommand(on: .begin, run: "")
    var row = GestureRow(
      gesture: WindowGesture(operation: .move, modifiers: [.fn], commands: [empty, empty, empty]))
    let ids = row.commandIDs
    row.removeCommand(ids[1])
    #expect(row.commandIDs == [ids[0], ids[2]])
    #expect(row.gesture.commands.count == 2)
  }

  @Test func aReloadKeepsTheCommandsOfARowItKeeps() {
    let withCommands = WindowGesture(operation: .move, modifiers: [.fn], commands: [begin, end])
    let old = GestureRow.rows(for: [withCommands], keeping: [])
    var rewritten = withCommands
    rewritten.commands.removeFirst()
    let new = GestureRow.rows(for: [rewritten], keeping: old)
    #expect(new[0].id == old[0].id)
    #expect(new[0].commandIDs == [old[0].commandIDs[1]])
  }
}
