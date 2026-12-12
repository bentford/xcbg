// Draws the xcbg app icon at 1024x1024 with CoreGraphics and writes it as a PNG.
//
//   swift scripts/icon/render-icon.swift out.png
//
// The concept: log lines streaking right into a prompt chevron. Build (the prompt),
// logs (the lines), fast (the streaks), on a plain dark tile. scripts/icon/make-icns.sh
// turns the PNG into Resources/AppIcon.icns.
import AppKit
import CoreGraphics

let size: CGFloat = 1024
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: a
    )
}

let space = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(
    data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
)!

// CoreGraphics' origin is bottom-left; flip so y grows downward like a design tool.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

func linear(_ colors: [CGColor], _ locs: [CGFloat], from: CGPoint, to: CGPoint) {
    let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locs)!
    ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

// MARK: Tile (macOS icon grid: 824pt body, 100pt margin, ~185pt corner radius)

let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Drop shadow under the tile
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 12), blur: 28, color: rgb(0x000000, 0.45))
ctx.addPath(tilePath)
ctx.setFillColor(rgb(0x12161D))
ctx.fillPath()
ctx.restoreGState()

// Body gradient
ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
linear([rgb(0x232A36), rgb(0x0D1016)], [0, 1], from: CGPoint(x: 0, y: tile.minY), to: CGPoint(x: 0, y: tile.maxY))

// Faint glow behind the chevron
let glow = CGGradient(
    colorsSpace: space, colors: [rgb(0x3DF5C8, 0.22), rgb(0x3DF5C8, 0)] as CFArray, locations: [0, 1]
)!
ctx.drawRadialGradient(
    glow, startCenter: CGPoint(x: 640, y: 512), startRadius: 0,
    endCenter: CGPoint(x: 640, y: 512), endRadius: 380, options: []
)
ctx.restoreGState()

// Thin top highlight on the rim
ctx.saveGState()
ctx.addPath(tilePath)
ctx.clip()
ctx.addPath(CGPath(roundedRect: tile.insetBy(dx: 2, dy: 2), cornerWidth: 183, cornerHeight: 183, transform: nil))
ctx.setLineWidth(4)
ctx.replacePathWithStrokedPath()
ctx.clip()
linear([rgb(0xFFFFFF, 0.18), rgb(0xFFFFFF, 0.0)], [0, 0.5], from: CGPoint(x: 0, y: tile.minY), to: CGPoint(x: 0, y: tile.maxY))
ctx.restoreGState()

// MARK: Log lines streaking into the chevron

// Each bar: y center, left x, right x, color. Right ends stop short of the chevron's
// left arm; left ends fade out so they read as speed streaks.
struct Bar { let y: CGFloat; let x0: CGFloat; let x1: CGFloat; let color: UInt32 }
let barHeight: CGFloat = 46
let bars = [
    Bar(y: 362, x0: 214, x1: 470, color: 0x7C8799),
    Bar(y: 452, x0: 252, x1: 540, color: 0x7C8799),
    Bar(y: 572, x0: 196, x1: 540, color: 0x3DF5C8),
    Bar(y: 662, x0: 286, x1: 470, color: 0x7C8799),
]

for bar in bars {
    let rect = CGRect(x: bar.x0, y: bar.y - barHeight / 2, width: bar.x1 - bar.x0, height: barHeight)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: barHeight / 2, cornerHeight: barHeight / 2, transform: nil))
    ctx.clip()
    linear(
        [rgb(bar.color, 0), rgb(bar.color, 0.95)], [0, 0.55],
        from: CGPoint(x: rect.minX, y: 0), to: CGPoint(x: rect.maxX, y: 0)
    )
    ctx.restoreGState()
}

// MARK: Chevron

let chevron = CGMutablePath()
chevron.move(to: CGPoint(x: 590, y: 322))
chevron.addLine(to: CGPoint(x: 780, y: 512))
chevron.addLine(to: CGPoint(x: 590, y: 702))
let stroked = chevron.copy(strokingWithWidth: 104, lineCap: .round, lineJoin: .round, miterLimit: 10)

ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 40, color: rgb(0x3DF5C8, 0.55))
ctx.addPath(stroked)
ctx.setFillColor(rgb(0x3DF5C8))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(stroked)
ctx.clip()
linear(
    [rgb(0xC6FF4D), rgb(0x3DF5C8), rgb(0x22C7E8)], [0, 0.5, 1],
    from: CGPoint(x: 560, y: 300), to: CGPoint(x: 800, y: 720)
)
ctx.restoreGState()

// MARK: Write

let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
let png = rep.representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: outPath))
print("Wrote \(outPath)")
