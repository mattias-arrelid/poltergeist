import PoltergeistCore
import SwiftUI

/// A schematic of the gesture: the window, the corner that follows the pointer
/// (filled dot) and the point that stays put (ring), for the current gesture
/// or else the last one: the rows above it say which. Before any gesture, just
/// the window, in grey.
struct GestureDiagram: View {
  let state: InspectorState

  /// Room around the window outline for the dots on its corners.
  private static let inset: CGFloat = 14
  /// Where a label beside the drawing has its baseline: a little below the
  /// top edge of the outline, not at the drawing's bottom.
  private static let baseline: CGFloat = inset + 10

  var body: some View {
    let session = state.session ?? state.lastSession
    GeometryReader { geometry in
      let box = CGRect(origin: .zero, size: geometry.size).insetBy(dx: Self.inset, dy: Self.inset)
      let tint: Color = session != nil ? .accentColor : .secondary
      ZStack {
        RoundedRectangle(cornerRadius: 6)
          .strokeBorder(tint.opacity(0.7), lineWidth: 1.5)
          .background(RoundedRectangle(cornerRadius: 6).fill(tint.opacity(0.08)))
          .frame(width: box.width, height: box.height)
          .position(x: box.midX, y: box.midY)
        if let session, let corner = session.corner {
          let mode = session.gesture.resizeMode
          let anchor = ResizeGeometry.anchor(of: box, corner: corner, mode: mode)
          let dragged = CGPoint(
            x: corner.isLeft ? box.minX : box.maxX, y: corner.isTop ? box.minY : box.maxY)
          Path { path in
            path.move(to: anchor)
            path.addLine(to: dragged)
          }
          .stroke(tint.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
          Circle().strokeBorder(tint, lineWidth: 2).frame(width: 12, height: 12).position(anchor)
          Circle().fill(tint).frame(width: 12, height: 12).position(dragged)
        } else if session != nil {
          Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
            .font(.title2)
            .foregroundStyle(tint)
            .position(x: box.midX, y: box.midY)
        }
      }
    }
    // A drawing, not a layout: the one fixed size in the windows.
    .frame(width: 130, height: 96)
    .alignmentGuide(.firstTextBaseline) { $0[.top] + Self.baseline }
    .alignmentGuide(.lastTextBaseline) { $0[.top] + Self.baseline }
    .help("Filled dot: follows the pointer. Ring: stays in place.")
    // A picture of what the rows above it say in words.
    .accessibilityHidden(true)
  }
}
