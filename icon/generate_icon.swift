import AppKit

// Usage's app icon (Dock, Cmd-Tab, Finder): the black-and-white Usage mark
// from paradoxica.co.uk, on a black plate.
//   swift icon/generate_icon.swift icon/icon_1024.png
//
// The mark is the site's SVG exactly (paradoxica-hub sites/paradoxica.uk/index.html,
// viewBox 136 136 752 752): a ring r344, stroke 64, white at 22%, and a white pie
// from 12 o'clock to 70%. The plate sits on the macOS icon grid (824 in 1024,
// corner 185), so it is the same size as every other app in the switcher.
// (Replaced the full-bleed purple gradient pie, 2026-12-05. That one is
// variation 0 in icon/variations.swift.)

let size = 1024
let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!

// Plate: black, with a #2A2A2A hairline so it holds its shape on a dark Dock.
let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
ctx.addPath(CGPath(roundedRect: plate, cornerWidth: 185, cornerHeight: 185, transform: nil))
ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
ctx.fillPath()
ctx.addPath(CGPath(roundedRect: plate.insetBy(dx: 2, dy: 2), cornerWidth: 183, cornerHeight: 183, transform: nil))
ctx.setStrokeColor(CGColor(srgbRed: 0.165, green: 0.165, blue: 0.165, alpha: 1))
ctx.setLineWidth(4)
ctx.strokePath()

// The mark, scaled from the site's 752-unit box to 576 pt, centred.
let scale: CGFloat = 576 / 752
let c = CGPoint(x: 512, y: 512)
let ringR = 344 * scale, ringW = 64 * scale

ctx.addEllipse(in: CGRect(x: c.x - ringR, y: c.y - ringR, width: ringR * 2, height: ringR * 2))
ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.22))
ctx.setLineWidth(ringW)
ctx.strokePath()

// Pie: the site's path ends at (184.84, 618.3) in y-down units, i.e. 70% round.
let sweep: CGFloat = 0.70 * 360
let pie = CGMutablePath()
pie.move(to: c)
pie.addArc(center: c, radius: ringR, startAngle: .pi / 2, endAngle: .pi / 2 - sweep * .pi / 180, clockwise: true)
pie.closeSubpath()
ctx.addPath(pie)
ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
ctx.fillPath()

let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outputPath))
print("Wrote \(outputPath)")
