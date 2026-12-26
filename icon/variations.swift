import AppKit

// Variations on Usage's icon, tightened (2026-12-03). Run:
//   swift icon/variations.swift mockups/icon-variations
// Every variant keeps the idea: a gradient pie, filled clockwise from 12 to ~70%.

let size: CGFloat = 1024
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "."
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let teal = NSColor(calibratedRed: 0.369, green: 0.918, blue: 0.831, alpha: 1)
let violet = NSColor(calibratedRed: 0.655, green: 0.545, blue: 0.980, alpha: 1)
let pink = NSColor(calibratedRed: 0.957, green: 0.447, blue: 0.714, alpha: 1)
let gradient = NSGradient(colorsAndLocations: (teal, 0), (violet, 0.5), (pink, 1))!
let purple = NSGradient(starting: NSColor(calibratedRed: 0.075, green: 0.06, blue: 0.2, alpha: 1),
                        ending: NSColor(calibratedRed: 0.22, green: 0.2, blue: 0.46, alpha: 1))!
let percent: CGFloat = 70

enum Plate { case purpleFull, purple, black }
struct Variant {
    let name: String
    var plate: Plate = .purple
    var ringInset: CGFloat          // outer edge of the mark from the plate's edge
    var ringWidth: CGFloat          // 0 = no track
    var ringAlpha: CGFloat = 0.12
    var gap: CGFloat = 0            // space between the track and the pie
    var arc: CGFloat = 0            // >0: draw the fill as an arc of this width (the app's wheel), not a pie
    var hairline = false            // track as a white hairline
}

// macOS grid: an 824 pt plate centred in 1024, corner radius ~185.
let gridPlate = NSRect(x: 100, y: 100, width: 824, height: 824)

func draw(_ v: Variant) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    let plateRect = v.plate == .purpleFull ? NSRect(x: 0, y: 0, width: size, height: size) : gridPlate
    let radius = v.plate == .purpleFull ? 200.0 : 185.0
    let platePath = NSBezierPath(roundedRect: plateRect, xRadius: radius, yRadius: radius)
    switch v.plate {
    case .black: NSColor.black.setFill(); platePath.fill()
    default: purple.draw(in: platePath, angle: -45)
    }

    let outer = plateRect.insetBy(dx: v.ringInset, dy: v.ringInset)   // outer edge of the whole mark
    let c = NSPoint(x: outer.midX, y: outer.midY)
    let R = outer.width / 2

    // Track
    if v.ringWidth > 0 {
        let r = R - v.ringWidth / 2
        let p = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        p.lineWidth = v.ringWidth
        (v.hairline ? NSColor(white: 1, alpha: 0.55) : NSColor(white: 1, alpha: v.ringAlpha)).setStroke()
        p.stroke()
    }

    let sweep = percent / 100 * 360
    let fillR = R - v.ringWidth - v.gap
    let path = NSBezierPath()
    if v.arc > 0 {
        // The wheel itself: an arc riding on the track, round ends.
        let r = R - v.arc / 2
        path.appendArc(withCenter: c, radius: r, startAngle: 90, endAngle: 90 - sweep, clockwise: true)
        path.lineWidth = v.arc
        path.lineCapStyle = .round
        let stroked = path.copy() as! NSBezierPath
        NSGraphicsContext.saveGraphicsState()
        // Clip to the stroke's outline by drawing the gradient through a mask.
        let mask = NSImage(size: NSSize(width: size, height: size))
        mask.lockFocus(); NSColor.white.setStroke(); stroked.stroke(); mask.unlockFocus()
        let cg = NSGraphicsContext.current!.cgContext
        cg.clip(to: CGRect(x: 0, y: 0, width: size, height: size),
                mask: mask.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
        gradient.draw(from: NSPoint(x: c.x, y: c.y + R), to: NSPoint(x: c.x, y: c.y - R), options: [])
        NSGraphicsContext.restoreGraphicsState()
    } else {
        path.move(to: c)
        path.appendArc(withCenter: c, radius: fillR, startAngle: 90, endAngle: 90 - sweep, clockwise: true)
        path.close()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        gradient.draw(from: NSPoint(x: c.x, y: c.y + fillR), to: NSPoint(x: c.x, y: c.y - fillR), options: [])
        NSGraphicsContext.restoreGraphicsState()
    }
    image.unlockFocus()
    return image
}

let variants: [Variant] = [
    // 0. As it is today (full-bleed plate, pie edge in the middle of the track).
    Variant(name: "0-current", plate: .purpleFull, ringInset: 136, ringWidth: 64),
    // 1. Tight: on the macOS grid, mark fills the plate, pie meets the track's inner edge.
    Variant(name: "1-tight", ringInset: 64, ringWidth: 52),
    // 2. Tight with a gap: a clean channel between track and pie, like a watch face.
    Variant(name: "2-gap", ringInset: 64, ringWidth: 40, gap: 26),
    // 3. No track: just the pie, as large as the plate allows.
    Variant(name: "3-pie-only", ringInset: 72, ringWidth: 0),
    // 4. The wheel: the app's own gauge, a gradient arc on its track.
    Variant(name: "4-wheel", ringInset: 92, ringWidth: 120, ringAlpha: 0.10, arc: 120),
    // 5. ★★★★★ × PARADOX: black plate, white hairline track, gradient pie.
    Variant(name: "5-paradox-hairline", plate: .black, ringInset: 72, ringWidth: 6, gap: 30, hairline: true),
    // 6. ★★★★★ × PARADOX wheel: black plate, the app's gauge exactly.
    Variant(name: "6-paradox-wheel", plate: .black, ringInset: 92, ringWidth: 120, ringAlpha: 0.10, arc: 120),
]

func png(_ img: NSImage, _ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for v in variants {
    let img = draw(v)
    try png(img, 1024).write(to: URL(fileURLWithPath: "\(outDir)/\(v.name).png"))
    try png(img, 64).write(to: URL(fileURLWithPath: "\(outDir)/\(v.name)-64.png"))
    print("wrote \(v.name)")
}
