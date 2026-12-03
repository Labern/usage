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
    case classic, greyLabel, classicFont, classicMedium, classicTwoTone, compact, typeset, twoTone, ring, ringOnly

    var label: String {
        switch self {
        case .classic: "Original"
        case .greyLabel: "Original · grey label"
        case .classicFont: "Original · font"
        case .classicMedium: "Original · bold %"
        case .classicTwoTone: "Original · two-tone"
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

    /// Every look uses the same facts the menu bar would show: the text of
    /// `menuBarText` (Percentage, Last turn, Next session — or "Out until" when
    /// out of usage — in your order, joined by your separator). A look only
    /// changes how it is set: font, weight, grey labels, shorter labels.
    static func make(look: MenuBarLook, settings: AppSettings, percent: Double, resetsAt: Date?, classicTitle: String,
                     menuBarText: String = "") -> MenuBarContent {
        let icon: Icon = settings.showPieIcon ? (settings.useRing ? .ring : .pie) : .none
        if look == .classic {
            return MenuBarContent(icon: icon, pieces: [MenuBarPiece(text: classicTitle, weight: .system)])
        }
        let sep = menuBarSeparator(settings.separatorStyle)
        let text = menuBarText.isEmpty ? classicTitle : menuBarText
        let segments = text.components(separatedBy: sep)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }

        // Split a segment into its label ("New session at ", "Out until ") and its value.
        func split(_ seg: String) -> (label: String, value: String) {
            for label in ["New session at ", "Out until "] where seg.hasPrefix(label) {
                return (label, String(seg.dropFirst(label.count)))
            }
            if seg.hasSuffix(" last turn") { return (" last turn", String(seg.dropLast(" last turn".count))) }
            return ("", seg)
        }
        let isFigure: (String) -> Bool = { $0.hasSuffix("%") && !$0.hasPrefix("+") && !$0.hasPrefix("<") }

        var out: [MenuBarPiece] = []
        let lead = icon == .none ? "" : (look == .compact || look == .typeset || look == .twoTone || look == .ring || look == .ringOnly ? " " : sep)
        if !lead.isEmpty { out.append(MenuBarPiece(text: lead, weight: look == .greyLabel ? .system : .regular, secondary: look != .greyLabel)) }

        let segs = look == .ringOnly ? segments.filter(isFigure) : segments
        for (i, seg) in segs.enumerated() {
            if i > 0 {
                let between = (look == .compact || look == .typeset || look == .ring) ? "  " : sep
                let grey = [.classicTwoTone, .twoTone, .ring].contains(look) || look == .compact
                out.append(MenuBarPiece(text: between, weight: (look == .compact || look == .greyLabel) ? .system : .regular, secondary: grey))
            }
            let (label, value) = split(seg)
            let figure = isFigure(value) && label.isEmpty
            switch look {
            case .greyLabel:
                // Exactly Original (system font, same separators), with only the
                // words "New session at" / "last turn" / "Out until" softly grey.
                if label.hasPrefix(" ") { out += [MenuBarPiece(text: value, weight: .system), MenuBarPiece(text: label, weight: .system, secondary: true)] }
                else if !label.isEmpty { out += [MenuBarPiece(text: label, weight: .system, secondary: true), MenuBarPiece(text: value, weight: .system)] }
                else { out.append(MenuBarPiece(text: seg, weight: .system)) }
            case .classicFont:
                out.append(MenuBarPiece(text: seg))
            case .classicMedium:
                out.append(MenuBarPiece(text: seg, weight: figure ? .medium : .regular))
            case .classicTwoTone:
                if label.hasPrefix(" ") { out += [MenuBarPiece(text: value), MenuBarPiece(text: label, secondary: true)] }
                else if !label.isEmpty { out += [MenuBarPiece(text: label, secondary: true), MenuBarPiece(text: value)] }
                else { out.append(MenuBarPiece(text: seg, weight: figure ? .medium : .regular)) }
            case .compact:
                out.append(MenuBarPiece(text: label.hasPrefix(" ") ? value : value, weight: .system))   // labels dropped
            case .typeset:
                out.append(MenuBarPiece(text: value, weight: figure ? .medium : .regular))
            case .twoTone:
                if figure { out.append(MenuBarPiece(text: value, weight: .medium)) }
                else if label == "New session at " { out.append(MenuBarPiece(text: "New session " + value, secondary: true)) }
                else { out.append(MenuBarPiece(text: label.hasPrefix(" ") ? value + label : label + value, secondary: true)) }
            case .ring, .ringOnly:
                out.append(MenuBarPiece(text: value, weight: figure ? .medium : .regular, secondary: !figure))
            case .classic:
                break
            }
        }
        return MenuBarContent(icon: icon, pieces: out)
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
