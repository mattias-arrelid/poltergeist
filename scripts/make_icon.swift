// Rasterises Resources/AppIcon.svg into an .iconset directory for `iconutil`.
// Run through `uv run scripts/dev.py icon`.
//
// AppKit reads SVG natively, so no extra tools are needed. The result is a
// plain .icns rather than an Icon Composer .icon: compiling those needs Xcode's
// actool, and the project also builds with the Command Line Tools alone.
import AppKit

guard CommandLine.arguments.count == 3 else {
  FileHandle.standardError.write(Data("usage: make_icon <icon.svg> <output.iconset>\n".utf8))
  exit(2)
}
let source = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])

guard let image = NSImage(contentsOf: source) else {
  FileHandle.standardError.write(Data("could not read \(source.path) as an image\n".utf8))
  exit(1)
}
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func render(pixels: Int) -> Data {
  let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
  NSGraphicsContext.current?.imageInterpolation = .high
  // Drawn from the vector source at every size, never scaled from a bitmap.
  image.draw(
    in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .sourceOver,
    fraction: 1)
  NSGraphicsContext.restoreGraphicsState()
  return bitmap.representation(using: .png, properties: [:])!
}

for points in [16, 32, 128, 256, 512] {
  for factor in [1, 2] {
    let name = factor == 1 ? "icon_\(points)x\(points).png" : "icon_\(points)x\(points)@2x.png"
    try render(pixels: points * factor).write(to: output.appendingPathComponent(name))
  }
}
print("wrote \(output.path)")
