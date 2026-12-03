import SwiftUI
import AppKit
import UsageCore

// MARK: - The menu bar item's looks
//
// The icon is always the Settings › Icon choice (Pie | Ring | Off); a look only
// changes the text. One description of what the menu bar shows, used
// by both the real status item and the preview in Settings, so they can't
// disagree. `classic` is the original string-based look, unchanged.

enum MenuBarLook: String, Codable, CaseIterable {
    case classic, compact, typeset, twoTone, ring, ringOnly

    var label: String {
        switch self {
        case .classic: "Classic"
        case .compact: "Compact"
        case .typeset: "Typeset"
        case .twoTone: "Two-tone"
        case .ring: "Short"
        case .ringOnly: "Figure only"
        }
    }
}

struct MenuBarPiece {
    enum Weight { case system, regular, medium }
    let text: String
    var weight: Weight = .regular
    var secondary = false
}

struct MenuBarContent {
    enum Icon { case none, pie, ring }
    var icon: Icon
    var pieces: [MenuBarPiece]

    static func make(look: MenuBarLook, settings: AppSettings, percent: Double, resetsAt: Date?, classicTitle: String) -> MenuBarContent {
        let pct = String(format: "%.0f%%", percent)
        let time = resetsAt?.formatted(date: .omitted, time: .shortened)
        let pie: Icon = settings.showPieIcon ? (settings.useRing ? .ring : .pie) : .none
        switch look {
        case .classic:
            return MenuBarContent(icon: pie, pieces: [MenuBarPiece(text: classicTitle, weight: .system)])
        case .compact:
            var p = [MenuBarPiece(text: pct, weight: .system)]
            if let time { p += [MenuBarPiece(text: "  ·  ", weight: .system, secondary: true), MenuBarPiece(text: time, weight: .system)] }
            return MenuBarContent(icon: pie, pieces: p)
        case .typeset:
            var p = [MenuBarPiece(text: pct, weight: .medium)]
            if let time { p.append(MenuBarPiece(text: "  " + time)) }
            return MenuBarContent(icon: pie, pieces: p)
        case .twoTone:
            var p = [MenuBarPiece(text: pct, weight: .medium)]
            if let time { p.append(MenuBarPiece(text: "  New session " + time, secondary: true)) }
            return MenuBarContent(icon: pie, pieces: p)
        case .ring:
            var p = [MenuBarPiece(text: pct, weight: .medium)]
            if let time { p.append(MenuBarPiece(text: "  " + time, secondary: true)) }
            return MenuBarContent(icon: pie, pieces: p)        // the Icon setting decides pie / ring / none
        case .ringOnly:
            return MenuBarContent(icon: pie, pieces: [MenuBarPiece(text: pct, weight: .medium)])
        }
    }

    func image(percent: Double) -> NSImage? {
        switch icon {
        case .none: return nil
        case .pie: return renderPieIconImage(percent: percent, trailingGap: 1)
        case .ring: return renderRingImage(percent: percent)
        }
    }

    static func nsFont(_ w: MenuBarPiece.Weight) -> NSFont {
        let system = NSFont.menuBarFont(ofSize: 0)
        switch w {
        case .system: return system
        case .regular: return NSFont(name: "Graphik-Regular", size: 13) ?? system
        case .medium: return NSFont(name: "Graphik-Medium", size: 13) ?? NSFont.systemFont(ofSize: 13, weight: .medium)
        }
    }

    /// For the status item: label colours, so it reads on light and dark menu bars.
    var attributedTitle: NSAttributedString {
        let out = NSMutableAttributedString()
        if icon != .none { out.append(NSAttributedString(string: " ")) }
        for p in pieces {
            out.append(NSAttributedString(string: p.text, attributes: [
                .font: Self.nsFont(p.weight),
                .foregroundColor: p.secondary ? NSColor.secondaryLabelColor : NSColor.labelColor,
                .baselineOffset: p.weight == .system ? 0 : -0.5,
            ]))
        }
        return out
    }

    /// For the Settings preview (a dark strip).
    var text: Text {
        pieces.reduce(Text("")) { acc, p in
            acc + Text(p.text).font(Font(Self.nsFont(p.weight)))
                .foregroundColor(p.secondary ? Color(white: 0.62) : Color(white: 0.92))
        }
    }
}
