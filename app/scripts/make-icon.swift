// Draws the Git Manager app icon (1024×1024 PNG).
//   swift scripts/make-icon.swift Resources/AppIcon-1024.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

// macOS icon grid: 824pt rounded square centred in 1024, with a soft shadow.
let inset: CGFloat = 100
let body = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let squircle = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: color(0x000000, 0.35))
ctx.addPath(squircle); ctx.setFillColor(color(0x1e1b4b)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(squircle); ctx.clip()
let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [color(0x312e81), color(0x4338ca), color(0x2563eb)] as CFArray,
                    locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: body.minX, y: body.maxY), end: CGPoint(x: body.maxX, y: body.minY), options: [])
// Soft top highlight.
let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                      colors: [color(0xffffff, 0.22), color(0xffffff, 0)] as CFArray, locations: [0, 1])!
ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 380, y: 860), startRadius: 0,
                       endCenter: CGPoint(x: 380, y: 860), endRadius: 560, options: [])
ctx.restoreGState()

// Branch lines: a trunk with one branch curving out to the right.
let trunkX: CGFloat = 400
let bottom = CGPoint(x: trunkX, y: 290), top = CGPoint(x: trunkX, y: 734), side = CGPoint(x: 648, y: 590)
ctx.setStrokeColor(color(0xffffff, 0.95))
ctx.setLineWidth(46)
ctx.setLineCap(.round)
ctx.move(to: bottom); ctx.addLine(to: top); ctx.strokePath()
ctx.move(to: CGPoint(x: trunkX, y: 380))
ctx.addCurve(to: CGPoint(x: side.x, y: side.y - 70),
             control1: CGPoint(x: trunkX, y: 500), control2: CGPoint(x: side.x, y: 430))
ctx.strokePath()

// Three nodes = three accounts, in the app's avatar colours.
func node(_ p: CGPoint, _ c1: UInt32, _ c2: UInt32, r: CGFloat = 78) {
    let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 18, color: color(0x000000, 0.35))
    ctx.setFillColor(color(0xffffff)); ctx.fillEllipse(in: rect.insetBy(dx: -16, dy: -16))
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addEllipse(in: rect); ctx.clip()
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [color(c1), color(c2)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
    ctx.restoreGState()
}
node(top, 0xa78bfa, 0x6366f1)
node(side, 0x22d3ee, 0x3b82f6)
node(bottom, 0xfbbf24, 0xf97316)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
