// Renders the app icon (1024×1024 PNG): purple comic panel, halftone, pink burst, white mic.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let S: CGFloat = 1024
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
func c(_ h: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
}
let ink = c(0x0B0B14), purple = c(0x7928CA), pink = c(0xFF2D95), cyan = c(0x00E5FF), yellow = c(0xFFD84D)

// macOS icon grid: 824×824 rounded square centred
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

// hard offset shadow
ink.setFill()
NSBezierPath(roundedRect: body.offsetBy(dx: 14, dy: -18), xRadius: 185, yRadius: 185).fill()

NSGraphicsContext.saveGraphicsState()
shape.addClip()
NSGradient(colors: [c(0x9A3BEA), purple, c(0x4A1580)])!.draw(in: body, angle: -60)

// halftone dots, bigger toward the bottom-right
for row in 0..<30 {
    for col in 0..<30 {
        let x = body.minX + CGFloat(col) * 28 + (row % 2 == 0 ? 0 : 14)
        let y = body.minY + CGFloat(row) * 28
        let t = (x - body.minX + (body.maxY - y)) / (2 * body.width)
        let r = 2 + 7 * max(0, t - 0.35)
        c(0xFFFFFF).withAlphaComponent(0.12).setFill()
        NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
    }
}

// starburst behind the mic
let center = NSPoint(x: 512, y: 540)
let burst = NSBezierPath()
let spikes = 14
for i in 0..<(spikes * 2) {
    let a = CGFloat(i) / CGFloat(spikes * 2) * 2 * .pi - .pi / 2
    let r: CGFloat = i % 2 == 0 ? 360 : 250
    let p = NSPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
    i == 0 ? burst.move(to: p) : burst.line(to: p)
}
burst.close()
pink.setFill(); burst.fill()
ink.setStroke(); burst.lineWidth = 14; burst.stroke()

// speed lines
cyan.setStroke()
for (i, y) in [250.0, 215.0, 180.0].enumerated() {
    let l = NSBezierPath()
    l.move(to: NSPoint(x: 160 + CGFloat(i) * 40, y: y))
    l.line(to: NSPoint(x: 420 + CGFloat(i) * 30, y: y))
    l.lineWidth = 16; l.lineCapStyle = .round; l.stroke()
}
NSGraphicsContext.restoreGraphicsState()

// mic: capsule + yoke + stand, white with ink outline
func micPath() -> NSBezierPath {
    let p = NSBezierPath()
    p.append(NSBezierPath(roundedRect: NSRect(x: 422, y: 470, width: 180, height: 290), xRadius: 90, yRadius: 90))
    return p
}
let capsule = micPath()
ink.setFill(); NSBezierPath(roundedRect: NSRect(x: 434, y: 456, width: 180, height: 290), xRadius: 90, yRadius: 90).fill()
c(0xFFF4DF).setFill(); capsule.fill()
ink.setStroke(); capsule.lineWidth = 16; capsule.stroke()
// grille lines
ink.setStroke()
for y in stride(from: 560.0, through: 690.0, by: 40.0) {
    let g = NSBezierPath(); g.move(to: NSPoint(x: 452, y: y)); g.line(to: NSPoint(x: 572, y: y)); g.lineWidth = 10; g.lineCapStyle = .round; g.stroke()
}
let yoke = NSBezierPath()
yoke.appendArc(withCenter: NSPoint(x: 512, y: 560), radius: 140, startAngle: 200, endAngle: 340, clockwise: false)
yoke.lineWidth = 22; yoke.lineCapStyle = .round; ink.setStroke(); yoke.stroke()
let stand = NSBezierPath(); stand.move(to: NSPoint(x: 512, y: 420)); stand.line(to: NSPoint(x: 512, y: 330))
stand.lineWidth = 22; stand.stroke()
let foot = NSBezierPath(roundedRect: NSRect(x: 430, y: 300, width: 164, height: 36), xRadius: 18, yRadius: 18)
yellow.setFill(); foot.fill(); foot.lineWidth = 12; foot.stroke()

// outer ink border
ink.setStroke(); shape.lineWidth = 22; shape.stroke()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
