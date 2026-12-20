// Draws the Siliconbar app icon (1024 x 1024 PNG). Usage: swift scripts/make-icon.swift <out.png>
// A dark rounded tile, a chip outline with pins, and five bars in the dashboard's colours.
import AppKit

let size = 1024
guard CommandLine.arguments.count > 1 else { fatalError("usage: make-icon.swift <out.png>") }

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> NSColor {
    NSColor(deviceRed: r, green: g, blue: b, alpha: a)
}

// Tile: the standard macOS icon grid leaves a margin around an 824 pt body.
let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = NSBezierPath(roundedRect: tile, xRadius: 186, yRadius: 186)

NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = color(0, 0, 0, 0.35)
shadow.shadowOffset = NSSize(width: 0, height: -12)
shadow.shadowBlurRadius = 24
shadow.set()
color(0.04, 0.05, 0.10).setFill()
tilePath.fill()
NSGraphicsContext.restoreGraphicsState()

NSGraphicsContext.saveGraphicsState()
tilePath.addClip()
NSGradient(starting: color(0.17, 0.19, 0.38), ending: color(0.04, 0.05, 0.10))!.draw(in: tile, angle: -90)
NSGradient(starting: color(1, 1, 1, 0.10), ending: color(1, 1, 1, 0))!
    .draw(in: NSRect(x: 100, y: 512, width: 824, height: 412), angle: -90)
NSGraphicsContext.restoreGraphicsState()

// Chip body and pins.
let chip = NSRect(x: 302, y: 302, width: 420, height: 420)
let pinColor = color(1, 1, 1, 0.55)
pinColor.setFill()
for i in 1...4 {
    let c = 302 + 420.0 / 5 * Double(i)
    for rect in [NSRect(x: c - 11, y: 722, width: 22, height: 46),   // top
                 NSRect(x: c - 11, y: 256, width: 22, height: 46),   // bottom
                 NSRect(x: 256, y: c - 11, width: 46, height: 22),   // left
                 NSRect(x: 722, y: c - 11, width: 46, height: 22)] { // right
        NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8).fill()
    }
}
let body = NSBezierPath(roundedRect: chip, xRadius: 76, yRadius: 76)
color(1, 1, 1, 0.07).setFill()
body.fill()
pinColor.setStroke()
body.lineWidth = 14
body.stroke()

// Five bars: E, P, S, GPU, ANE.
let colors = [color(0.39, 0.90, 0.78), color(0.25, 0.55, 1.0), color(0.48, 0.42, 1.0),
              color(0.30, 0.85, 0.40), color(1.0, 0.35, 0.55)]
let heights: [Double] = [110, 190, 262, 150, 218]
let barWidth = 38.0, gap = 22.0, baseline = 352.0
let startX = 512 - (5 * barWidth + 4 * gap) / 2
for (i, h) in heights.enumerated() {
    let x = startX + Double(i) * (barWidth + gap)
    let r = NSRect(x: x, y: baseline, width: barWidth, height: h)
    colors[i].setFill()
    NSBezierPath(roundedRect: r, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
}

NSGraphicsContext.restoreGraphicsState()
let png = rep.representation(using: .png, properties: [:])!
try png.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
