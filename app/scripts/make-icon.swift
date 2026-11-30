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

// Black mono: a pure black squircle with a hairline edge.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: color(0x000000, 0.45))
ctx.addPath(squircle); ctx.setFillColor(color(0x000000)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(squircle); ctx.clip()
let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [color(0x1c1c1e), color(0x000000)] as CFArray, locations: [0, 0.75])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
ctx.restoreGState()
ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 2, dy: 2), cornerWidth: 184, cornerHeight: 184, transform: nil))
ctx.setStrokeColor(color(0xffffff, 0.14)); ctx.setLineWidth(4); ctx.strokePath()

// "Quiet branch": an all-white branch; only the active account's dot is lit.
// (Coordinates are bottom-up: y = 1024 - y in the SVG mockup, design/logo/logo-5.svg.)
let trunkX: CGFloat = 412
let top = CGPoint(x: trunkX, y: 724), bottom = CGPoint(x: trunkX, y: 300), active = CGPoint(x: 612, y: 624)
ctx.setStrokeColor(color(0xffffff))
ctx.setLineWidth(40)
ctx.setLineCap(.round)
ctx.move(to: bottom); ctx.addLine(to: top); ctx.strokePath()
ctx.move(to: CGPoint(x: trunkX, y: 364))
ctx.addCurve(to: CGPoint(x: active.x, y: 568),
             control1: CGPoint(x: trunkX, y: 476), control2: CGPoint(x: active.x, y: 444))
ctx.strokePath()

// Two quiet accounts: white rings.
for p in [top, bottom] {
    let r: CGFloat = 62
    let rect = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
    ctx.setFillColor(color(0x000000)); ctx.fillEllipse(in: rect)
    ctx.setLineWidth(36); ctx.strokeEllipse(in: rect)
}
// The active account: one coloured dot.
ctx.setFillColor(color(0x000000)); ctx.fillEllipse(in: CGRect(x: active.x - 82, y: active.y - 82, width: 164, height: 164))
ctx.setFillColor(color(0x0ea5e9)); ctx.fillEllipse(in: CGRect(x: active.x - 64, y: active.y - 64, width: 128, height: 128))

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
