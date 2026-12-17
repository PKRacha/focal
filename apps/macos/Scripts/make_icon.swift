// Draws the Focal logo (focus ring + check + AI spark) and writes a 1024px PNG.
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// macOS icon grid: 824pt rounded square centred in 1024
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let path = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: NSColor.black.withAlphaComponent(0.28).cgColor)
ctx.addPath(path); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(path); ctx.clip()
let cs = CGColorSpaceCreateDeviceRGB()
let g = CGGradient(colorsSpace: cs, colors: [
    NSColor(red: 0.52, green: 0.45, blue: 1.00, alpha: 1).cgColor,
    NSColor(red: 0.33, green: 0.27, blue: 0.86, alpha: 1).cgColor,
    NSColor(red: 0.20, green: 0.16, blue: 0.55, alpha: 1).cgColor] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(g, start: CGPoint(x: 140, y: 924), end: CGPoint(x: 884, y: 100), options: [])
// soft top glow
let glow = CGGradient(colorsSpace: cs, colors: [NSColor.white.withAlphaComponent(0.22).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 380, y: 820), startRadius: 0, endCenter: CGPoint(x: 380, y: 820), endRadius: 560, options: [])
ctx.restoreGState()

let c = CGPoint(x: 500, y: 500)
// outer focus ring (open arc, like a lens)
ctx.setLineCap(.round)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.35).cgColor)
ctx.setLineWidth(34)
ctx.addArc(center: c, radius: 290, startAngle: .pi * 0.30, endAngle: .pi * 1.92, clockwise: false)
ctx.strokePath()
// inner ring
ctx.setStrokeColor(NSColor.white.cgColor)
ctx.setLineWidth(52)
ctx.addEllipse(in: CGRect(x: c.x - 195, y: c.y - 195, width: 390, height: 390))
ctx.strokePath()
// check
ctx.setLineJoin(.round)
ctx.setLineWidth(62)
ctx.move(to: CGPoint(x: 405, y: 505))
ctx.addLine(to: CGPoint(x: 478, y: 430))
ctx.addLine(to: CGPoint(x: 610, y: 580))
ctx.strokePath()
// AI spark (4-point star) top-right
func spark(_ p: CGPoint, _ r: CGFloat) {
    let w = r * 0.28
    ctx.move(to: CGPoint(x: p.x, y: p.y + r))
    ctx.addQuadCurve(to: CGPoint(x: p.x + r, y: p.y), control: CGPoint(x: p.x + w, y: p.y + w))
    ctx.addQuadCurve(to: CGPoint(x: p.x, y: p.y - r), control: CGPoint(x: p.x + w, y: p.y - w))
    ctx.addQuadCurve(to: CGPoint(x: p.x - r, y: p.y), control: CGPoint(x: p.x - w, y: p.y - w))
    ctx.addQuadCurve(to: CGPoint(x: p.x, y: p.y + r), control: CGPoint(x: p.x - w, y: p.y + w))
    ctx.closePath()
}
ctx.setFillColor(NSColor(red: 1.0, green: 0.86, blue: 0.42, alpha: 1).cgColor)
spark(CGPoint(x: 745, y: 750), 92); ctx.fillPath()
ctx.setFillColor(NSColor.white.withAlphaComponent(0.85).cgColor)
spark(CGPoint(x: 820, y: 640), 38); ctx.fillPath()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
