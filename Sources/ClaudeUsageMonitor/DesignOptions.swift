import SwiftUI
import AppKit
import UsageCore

// MARK: - Mock-ups: selector button styles, and the menu bar item
//
// Renderer only (`Usage --render`). Nothing here is used by the live app.

enum ChoiceStyle: String, CaseIterable {
    case underline, segmented, softFill, inverted, brackets, dot

    var name: String {
        switch self {
        case .underline: "Underline (now)"
        case .segmented: "Segmented hairline"
        case .softFill: "Soft fill"
        case .inverted: "Inverted label"
        case .brackets: "Brackets"
        case .dot: "Dot"
        }
    }
}

/// A row of choices drawn in one of the styles.
struct StyledChoice: View {
    let options: [String]
    let chosen: Int
    let style: ChoiceStyle
    var size: CGFloat = 14

    var body: some View {
        switch style {
        case .segmented:
            HStack(spacing: 0) {
                ForEach(options.indices, id: \.self) { i in
                    Text(options[i]).font(Brand.sans(size - 1))
                        .foregroundStyle(i == chosen ? Brand.ground : Brand.muted)
                        .padding(.horizontal, 14).frame(height: 28)
                        .background(i == chosen ? Brand.ink : Color.clear)
                    if i < options.count - 1 { Rectangle().fill(Brand.hairlineInk).frame(width: 1, height: 28) }
                }
            }
            .overlay(Rectangle().strokeBorder(Brand.hairlineInk, lineWidth: 1))
            .fixedSize()
        default:
            HStack(spacing: style == .brackets ? 10 : 18) {
                ForEach(options.indices, id: \.self) { i in item(options[i], i == chosen) }
            }
            .fixedSize()
        }
    }

    @ViewBuilder
    private func item(_ text: String, _ on: Bool) -> some View {
        let word = Text(text).font(Brand.sans(size)).foregroundStyle(on ? Brand.ink : Brand.muted)
        switch style {
        case .underline:
            VStack(spacing: 5) { word; Rectangle().fill(on ? Brand.ink : .clear).frame(height: 1) }.fixedSize()
        case .softFill:
            word.padding(.horizontal, 12).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(on ? Site.surface2 : Color.clear))
        case .inverted:
            Text(text).font(Brand.sans(size, medium: on)).foregroundStyle(on ? Brand.ground : Brand.muted)
                .padding(.horizontal, 8).frame(height: 24)
                .background(on ? Brand.ink : Color.clear)
        case .brackets:
            HStack(spacing: 6) {
                Text("[").font(Brand.sans(size + 4)).foregroundStyle(on ? Brand.ink : .clear)
                word
                Text("]").font(Brand.sans(size + 4)).foregroundStyle(on ? Brand.ink : .clear)
            }
        case .dot:
            HStack(spacing: 7) {
                Circle().fill(on ? Brand.ink : Color.clear).frame(width: 5, height: 5)
                word
            }
        case .segmented:
            word
        }
    }
}

/// The Appearance section (and Pie colour) drawn in one style.
struct ChoiceStyleSample: View {
    let style: ChoiceStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("APPEARANCE").font(Brand.sans(10.5)).tracking(1.4).foregroundStyle(Brand.muted)
            StyledChoice(options: ["Legacy", "Minimalist"], chosen: 1, style: style)
            StyledChoice(options: ["Standard", "Centred"], chosen: 1, style: style, size: 13)
            row("Model Usage") { StyledChoice(options: ["On", "Off"], chosen: 0, style: style) }
            row("Pie colour") { StyledChoice(options: ["Legacy", "Modern"], chosen: 1, style: style) }
        }
        .padding(.horizontal, 28).padding(.vertical, 24)
        .frame(width: 420, alignment: .leading)
        .background(Brand.ground)
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack { Text(label).font(Brand.sans(15)).foregroundStyle(Brand.ink); Spacer(); c() }
    }
}

// MARK: - The menu bar item

enum MenuBarStyle: String, CaseIterable {
    case now, compact, graphik, twoTone, ring, ringOnly

    var name: String {
        switch self {
        case .now: "As now"
        case .compact: "Compact"
        case .graphik: "Graphik"
        case .twoTone: "Two-tone"
        case .ring: "Ring"
        case .ringOnly: "Ring only"
        }
    }

    var note: String {
        switch self {
        case .now: "Today: pie, then › 28% › New session at 4:29 in the system font."
        case .compact: "The same facts, fewer words: the time only, a thin dot between."
        case .graphik: "Your face in the menu bar: Graphik Medium for the figure, Regular for the time."
        case .twoTone: "The figure in white, the time in grey, as in the popover."
        case .ring: "A thin ring in the wheel's colours instead of the pie, then the figure."
        case .ringOnly: "Just the ring and the figure: the least that still says it."
        }
    }
}

/// A menu bar ring: the wheel in miniature, in its gradient.
func renderRingImage(percent: Double, diameter: CGFloat = 15) -> NSImage {
    cachedIcon("ring|\(Int(percent.rounded()))|\(diameter)") { drawRingImage(percent: percent, diameter: diameter) }
}

private func drawRingImage(percent: Double, diameter: CGFloat) -> NSImage {
    NSImage(size: NSSize(width: diameter + 1, height: diameter), flipped: false) { _ in
        let c = NSPoint(x: diameter / 2, y: diameter / 2), r = diameter / 2 - 1.6
        let track = NSBezierPath(); track.appendArc(withCenter: c, radius: r, startAngle: 0, endAngle: 360)
        track.lineWidth = 2.2; NSColor(white: 1, alpha: 0.18).setStroke(); track.stroke()
        let sweep = CGFloat(min(max(percent, 0), 100) / 100) * 360
        guard sweep > 0 else { return true }
        // The arc as a shape (its stroke outline), filled with one smooth conic
        // gradient: the colours blend, no segments.
        let arc = CGMutablePath()
        arc.addArc(center: c, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - sweep * .pi / 180, clockwise: true)
        let outline = arc.copy(strokingWithWidth: 2.2, lineCap: .butt, lineJoin: .miter, miterLimit: 1)
        WheelPalette.fillConic(outline, center: c, radius: r + 1.2, startAngle: 90, sweep: sweep, spanFilled: true)
        return true
    }
}

struct MenuBarStyleSample: View {
    let style: MenuBarStyle
    let percent = 28.0

    private var menuFont: Font { Font(NSFont.menuBarFont(ofSize: 0)) }
    private func graphik(_ medium: Bool) -> Font {
        let name = medium ? "Graphik-Medium" : "Graphik-Regular"
        return NSFont(name: name, size: 13) != nil ? .custom(name, fixedSize: 13) : menuFont
    }

    var body: some View {
        VStack(spacing: 10) {
            item
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .background(Color(white: 0.06))
            Text(style.note).font(Brand.sans(11)).foregroundStyle(Brand.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(20)
        .frame(width: 420)
        .background(Brand.ground)
    }

    @ViewBuilder
    private var item: some View {
        let white = Color(white: 0.92), grey = Color(white: 0.62)
        switch style {
        case .now:
            HStack(spacing: 2) {
                Image(nsImage: renderPieIconImage(percent: percent, trailingGap: 1))
                Text(" ›  28%  ›  New session at 4:29").font(menuFont).foregroundStyle(white)
            }
        case .compact:
            HStack(spacing: 6) {
                Image(nsImage: renderPieIconImage(percent: percent, trailingGap: 0))
                Text("28%").font(menuFont).foregroundStyle(white)
                Text("·").font(menuFont).foregroundStyle(grey)
                Text("4:29").font(menuFont).foregroundStyle(white)
            }
        case .graphik:
            HStack(spacing: 7) {
                Image(nsImage: renderPieIconImage(percent: percent, trailingGap: 0))
                Text("28%").font(graphik(true)).foregroundStyle(white)
                Text("4:29").font(graphik(false)).foregroundStyle(white)
            }
        case .twoTone:
            HStack(spacing: 7) {
                Image(nsImage: renderPieIconImage(percent: percent, trailingGap: 0))
                Text("28%").font(graphik(true)).foregroundStyle(white)
                Text("New session 4:29").font(graphik(false)).foregroundStyle(grey)
            }
        case .ring:
            HStack(spacing: 7) {
                Image(nsImage: renderRingImage(percent: percent))
                Text("28%").font(graphik(true)).foregroundStyle(white)
                Text("4:29").font(graphik(false)).foregroundStyle(grey)
            }
        case .ringOnly:
            HStack(spacing: 6) {
                Image(nsImage: renderRingImage(percent: percent))
                Text("28%").font(graphik(true)).foregroundStyle(white)
            }
        }
    }
}

// MARK: - Toggle styles

enum ToggleLook: String, CaseIterable {
    case switchNow, onOff, checkbox, roundedCheck, square, dot, tickRing, tickDot, word
    var name: String {
        switch self {
        case .switchNow: "Switch (gone)"
        case .roundedCheck: "Rounded checkbox"
        case .tickRing: "Dot, tick breaking out"
        case .tickDot: "Filled dot, tick breaking out"
        case .onOff: "On | Off"
        case .checkbox: "Checkbox"
        case .square: "Square"
        case .dot: "Dot"
        case .word: "One word"
        }
    }
}

struct ToggleMark: View {
    let on: Bool
    let look: ToggleLook
    var body: some View {
        switch look {
        case .switchNow:
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(on ? Brand.ink : Color.clear)
                Capsule().strokeBorder(on ? Brand.ink : Brand.hairlineInk, lineWidth: 1)
                Circle().fill(on ? Brand.ground : Brand.muted).frame(width: 10, height: 10).padding(.horizontal, 3)
            }
            .frame(width: 28, height: 16)
        case .onOff:
            StyledChoice(options: ["On", "Off"], chosen: on ? 0 : 1, style: .underline)
        case .checkbox:
            ZStack {
                Rectangle().strokeBorder(on ? Brand.ink : Brand.hairlineInk, lineWidth: 1)
                if on { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Brand.ink) }
            }
            .frame(width: 15, height: 15)
        case .roundedCheck:
            // Softer corners; on, it fills white and the tick turns black.
            ZStack {
                RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(on ? Brand.ink : Color.clear)
                RoundedRectangle(cornerRadius: 4.5, style: .continuous).strokeBorder(on ? Brand.ink : Brand.hairlineInk, lineWidth: 1)
                if on { Image(systemName: "checkmark").font(.system(size: 9.5, weight: .heavy)).foregroundStyle(Brand.ground) }
            }
            .frame(width: 16, height: 16)
        case .tickRing, .tickDot:
            TickDot(on: on, filled: look == .tickDot)
        case .square:
            Rectangle().fill(on ? Brand.ink : Color.clear)
                .overlay(Rectangle().strokeBorder(on ? Brand.ink : Brand.hairlineInk, lineWidth: 1))
                .frame(width: 12, height: 12)
        case .dot:
            Circle().fill(on ? Brand.ink : Color.clear)
                .overlay(Circle().strokeBorder(on ? Brand.ink : Brand.hairlineInk, lineWidth: 1))
                .frame(width: 11, height: 11)
        case .word:
            Text(on ? "On" : "Off").font(Brand.sans(14)).foregroundStyle(on ? Brand.ink : Brand.muted)
        }
    }
}

/// The Menu bar section's switches in one toggle style.
struct ToggleLookSample: View {
    let look: ToggleLook
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("MENU BAR").font(Brand.sans(10.5)).tracking(1.4).foregroundStyle(Brand.muted)
            row("Pie icon", nil, true)
            row("Percentage", nil, true)
            row("Last turn", "+0.41%", false)
            row("Next session", "New session at 23:29", true)
        }
        .padding(.horizontal, 28).padding(.vertical, 24)
        .frame(width: 420, alignment: .leading)
        .background(Brand.ground)
    }
    private func row(_ label: String, _ detail: String?, _ on: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(Brand.sans(15)).foregroundStyle(Brand.ink)
                if let detail { Text(detail).font(Brand.sans(12.5)).foregroundStyle(Brand.muted) }
            }
            Spacer()
            ToggleMark(on: on, look: look)
        }
    }
}

/// A tick shape: short stroke down, long stroke up and out to the right.
struct TickShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + r.width * 0.10, y: r.minY + r.height * 0.55))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.38, y: r.minY + r.height * 0.82))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.98, y: r.minY + r.height * 0.02))
        return p
    }
}

/// A bigger dot whose tick overshoots the circle, up and to the right.
/// Filled: white dot, black tick inside it, white where the tick leaves it.
struct TickDot: View {
    let on: Bool, filled: Bool
    private let d: CGFloat = 16
    var body: some View {
        ZStack {
            if on {
                if filled {
                    TickShape().stroke(Brand.ink, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        .frame(width: d * 1.15, height: d * 1.05).offset(x: d * 0.22, y: -d * 0.18)
                    Circle().fill(Brand.ink).frame(width: d, height: d)
                    TickShape().stroke(Brand.ground, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                        .frame(width: d * 1.15, height: d * 1.05).offset(x: d * 0.22, y: -d * 0.18)
                        .mask(Circle().frame(width: d, height: d))
                } else {
                    Circle().strokeBorder(Brand.ink, lineWidth: 1).frame(width: d, height: d)
                    TickShape().stroke(Brand.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .frame(width: d * 1.15, height: d * 1.05).offset(x: d * 0.22, y: -d * 0.18)
                }
            } else {
                Circle().strokeBorder(Brand.hairlineInk, lineWidth: 1).frame(width: d, height: d)
            }
        }
        .frame(width: d + 8, height: d + 8)
    }
}
