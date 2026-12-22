import CoreGraphics
import Testing

@testable import PoltergeistCore

@Suite struct GestureDrawingTests {
  /// Every kind of gesture the demo shows differently.
  static let gestures: [WindowGesture] = {
    var gestures: [WindowGesture] = []
    for operation in WindowGesture.Operation.allCases {
      for press in Press.allCases {
        gestures.append(WindowGesture(operation: operation, modifiers: [.fn], press: press))
      }
    }
    for mode in ResizeMode.allCases {
      gestures.append(
        WindowGesture(
          operation: .resize, modifiers: [.fn], resizeFromNearestCorner: true,
          resizeMode: mode))
    }
    gestures.append(
      WindowGesture(
        operation: .move, modifiers: [.fn],
        commands: [GestureCommand(on: .begin, run: "a"), GestureCommand(on: .end, run: "b")]))
    return gestures
  }()

  private static func kind(_ shape: GestureMark.Shape) -> String {
    switch shape {
    case .roundedRect: "roundedRect"
    case .ellipse: "ellipse"
    case .polyline(let points, let closed): "polyline \(points.count) \(closed)"
    }
  }

  /// Core Animation interpolates between moments mark by mark: each mark is
  /// the same kind of shape, with the same dashes, at every moment of every
  /// gesture, still or live.
  @Test func everySceneHasTheSameMarks() {
    let reference = GestureScene.idle.marks
    var scenes = Self.gestures.flatMap { GestureDemo(gesture: $0).moments(rate: 60).map(\.scene) }
    scenes.append(
      GestureScene.live(
        gesture: Self.gestures[0], corner: .topLeft,
        start: CGRect(x: 0, y: 0, width: 400, height: 300),
        frame: CGRect(x: 10, y: 10, width: 300, height: 200), pointer: CGPoint(x: 20, y: 20),
        screen: CGRect(x: 0, y: 0, width: 1440, height: 900)))
    for scene in scenes {
      let marks = scene.marks
      #expect(marks.count == reference.count)
      for (mark, expected) in zip(marks, reference) {
        #expect(Self.kind(mark.shape) == Self.kind(expected.shape))
      }
    }
    for gesture in Self.gestures {
      let moments = GestureDemo(gesture: gesture).moments(rate: 60).map(\.scene.marks)
      for index in reference.indices {
        #expect(Set(moments.map { $0[index].dash }).count == 1)
      }
    }
  }

  /// One round, from its start to its end, which the next round starts
  /// from: faded out at both.
  @Test func momentsAreOneRound() {
    let moments = GestureDemo(gesture: Self.gestures[0]).moments(rate: 60)
    #expect(moments.first?.time == 0)
    #expect(moments.last?.time == GestureDemo.duration)
    #expect(moments.first?.scene.opacity == 0)
    #expect((moments.last?.scene.opacity ?? 1) < 0.01)
    #expect(zip(moments, moments.dropFirst()).allSatisfy { $0.time < $1.time })
  }

  /// What is not in the scene is not seen: no screen in a demo, no resize
  /// corners in a move, the other window in one place only.
  @Test func absentMarksAreNotSeen() {
    let scene = GestureDemo(gesture: Self.gestures[0]).scene(at: GestureDemo.stillTime)
    let seen = scene.marks.filter { $0.opacity > 0 }
    #expect(!seen.contains { $0.fill == .quinaryLabel })
    #expect(!seen.contains { $0.dash == [3, 3] })
    // Two windows of eight marks, and the pointer.
    #expect(seen.filter { $0.fill == .textBackground }.count == 2)
    #expect(seen.last?.fill == .black)
  }

  /// The window is outlined in the tint while the keys are held.
  @Test func theWindowIsTheHandleWhileTheKeysAreHeld() {
    let demo = GestureDemo(gesture: Self.gestures[0])
    let held = demo.scene(at: GestureDemo.stillTime).marks
    let resting = demo.scene(at: GestureDemo.restTime).marks
    #expect(held.contains { $0.stroke == .accent(opacity: 0.8) && $0.opacity == 1 })
    #expect(!resting.contains { $0.stroke == .accent(opacity: 0.8) && $0.opacity == 1 })
    // Before any gesture, a window in grey.
    #expect(GestureScene.idle.marks.contains { $0.stroke == .secondaryLabel(opacity: 0.8) })
  }

  @Test func capsAreLitAsTheSceneSays() {
    let gesture = WindowGesture(
      operation: .move, modifiers: [.fn, .shift], press: .virtual,
      commands: [GestureCommand(on: .end, run: "b")])
    let demo = GestureDemo(gesture: gesture)
    let held = demo.scene(at: GestureDemo.stillTime)
    #expect(held.lit(.key(.fn)) == 1)
    #expect(held.lit(.key(.control)) == 0)
    #expect(!held.uses(.key(.control)))
    #expect(held.lit(.press) == 1)
    #expect(!held.uses(.command(.begin)))
    let ending = demo.scene(at: demo.end + GestureDemo.commandHold / 2)
    #expect(ending.lit(.command(.end)) == 1)
    #expect(ending.lit(.key(.fn)) == 0)
  }
}
