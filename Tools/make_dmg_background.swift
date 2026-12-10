// Draws the disk image window's background picture (600x400 points) at 1x and 2x.
// Usage: swift Tools/make_dmg_background.swift <icon png> <output dir>
// Then: tiffutil -cathidpicheck <dir>/bg.png <dir>/bg@2x.png -out Resources/dmg/background.tiff
//
// The icons Finder draws sit at (150,185) and (450,185), 128 px, labels below — keep in
// step with Tools/capture_dmg_layout.sh.
import AppKit

let args = CommandLine.arguments
guard args.count == 3, let icon = NSImage(contentsOfFile: args[1]) else {
  print("usage: make_dmg_background.swift <icon png> <output dir>"); exit(1)
}
let outDir = args[2]
let size = CGSize(width: 600, height: 400)
let blue = NSColor(srgbRed: 0.04, green: 0.39, blue: 0.88, alpha: 1)

func render(scale: CGFloat, to file: String) {
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale),
                             pixelsHigh: Int(size.height * scale), bitsPerSample: 8,
                             samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  rep.size = size  // points, so 2x gets 144 dpi
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  let ctx = NSGraphicsContext.current!.cgContext
  // Flip so y runs down, as in Finder's icon positions.
  ctx.translateBy(x: 0, y: size.height); ctx.scaleBy(x: 1, y: -1)
  let flipped = NSGraphicsContext(cgContext: ctx, flipped: true)
  NSGraphicsContext.current = flipped

  // Soft blue wash.
  NSGradient(starting: NSColor(srgbRed: 0.95, green: 0.97, blue: 1.0, alpha: 1),
             ending: NSColor(srgbRed: 0.85, green: 0.91, blue: 1.0, alpha: 1))!
    .draw(in: CGRect(origin: .zero, size: size), angle: 90)

  // Header: small icon + name.
  icon.draw(in: CGRect(x: 24, y: 22, width: 30, height: 30))
  let title = NSAttributedString(string: "SnagAnything", attributes: [
    .font: NSFont.systemFont(ofSize: 18, weight: .semibold),
    .foregroundColor: NSColor(srgbRed: 0.08, green: 0.12, blue: 0.22, alpha: 1)])
  title.draw(at: CGPoint(x: 62, y: 26))

  // Dashed curved arrow from the app to Applications.
  let path = NSBezierPath()
  path.move(to: CGPoint(x: 236, y: 196))
  path.curve(to: CGPoint(x: 362, y: 186), controlPoint1: CGPoint(x: 270, y: 226),
             controlPoint2: CGPoint(x: 330, y: 222))
  path.lineWidth = 3; path.lineCapStyle = .round
  path.setLineDash([7, 7], count: 2, phase: 0)
  blue.setStroke(); path.stroke()
  let head = NSBezierPath()
  head.move(to: CGPoint(x: 352, y: 176)); head.line(to: CGPoint(x: 364, y: 185))
  head.line(to: CGPoint(x: 350, y: 192))
  head.lineWidth = 3; head.lineCapStyle = .round; head.lineJoinStyle = .round
  head.stroke()

  // Instruction under the icons.
  let para = NSMutableParagraphStyle(); para.alignment = .center
  let caption = NSAttributedString(string: "Drag SnagAnything onto Applications to install it.",
    attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium),
                 .foregroundColor: NSColor(srgbRed: 0.20, green: 0.26, blue: 0.38, alpha: 1),
                 .paragraphStyle: para])
  caption.draw(in: CGRect(x: 0, y: 320, width: size.width, height: 24))

  NSGraphicsContext.restoreGraphicsState()
  try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
}

render(scale: 1, to: "\(outDir)/bg.png")
render(scale: 2, to: "\(outDir)/bg@2x.png")
print("wrote \(outDir)/bg.png and bg@2x.png")
