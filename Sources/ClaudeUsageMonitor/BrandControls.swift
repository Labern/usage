import SwiftUI
import AppKit
import UsageCore

// MARK: - Settings and Quit, in the brand's hand
//
// Grey at rest, white under the pointer. The only motion is a short fade and,
// for the cog, an eighth of a turn: a hint, not a show. Reduce Motion keeps
// the fade and drops the turn.

enum ControlsStyle: String, CaseIterable {
    /// As installed: a light cog and the word Quit.
    case original
    /// Hairline cog and power glyphs, no words.
    case glyphs
    /// "Settings  Quit" in Graphik.
    case words
    /// "SETTINGS · QUIT" in small tracked capitals.
    case caps
    /// One quiet ellipsis that opens a menu with both.
    case ellipsis
}

extension Brand {
    nonisolated(unsafe) static var controlsStyle: ControlsStyle = .original
}

/// Grey → white on hover, with an optional eighth-turn for a glyph.
private struct HoverInk<Label: View>: View {
    var turns = false
    let action: () -> Void
    let help: String
    @ViewBuilder let label: () -> Label
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            label()
                .rotationEffect(.degrees(turns && hover && !reduceMotion ? 45 : 0))
                .foregroundStyle(hover ? Brand.ink : Brand.muted)
                .frame(minWidth: 22, minHeight: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(Text(help))
        .onHover { inside in
            withAnimation(.easeOut(duration: reduceMotion ? 0.12 : 0.22)) { hover = inside }
        }
    }
}

struct PopoverControls: View {
    var style: ControlsStyle = Brand.controlsStyle
    let onSettings: () -> Void
    let onQuit: () -> Void

    var body: some View {
        switch style {
        case .original:
            HStack(spacing: 12) {
                HoverInk(turns: true, action: onSettings, help: "Settings") {
                    Image(systemName: "gearshape").font(.system(size: 13, weight: .light))
                }
                HoverInk(action: onQuit, help: "Quit Usage") { Text("Quit").font(Brand.sans(13)) }
            }
        case .glyphs:
            HStack(spacing: 10) {
                HoverInk(turns: true, action: onSettings, help: "Settings") {
                    Image(systemName: "gearshape").font(.system(size: 13, weight: .ultraLight))
                }
                HoverInk(action: onQuit, help: "Quit Usage") {
                    Image(systemName: "power").font(.system(size: 12, weight: .ultraLight))
                }
            }
        case .words:
            HStack(spacing: 16) {
                HoverInk(action: onSettings, help: "Settings") { Text("Settings").font(Brand.sans(12)) }
                HoverInk(action: onQuit, help: "Quit Usage") { Text("Quit").font(Brand.sans(12)) }
            }
        case .caps:
            HStack(spacing: 6) {
                HoverInk(action: onSettings, help: "Settings") {
                    Text("SETTINGS").font(Brand.sans(9.5)).tracking(1.4)
                }
                Text("·").font(Brand.sans(9.5)).foregroundStyle(Brand.hairlineInk)
                HoverInk(action: onQuit, help: "Quit Usage") {
                    Text("QUIT").font(Brand.sans(9.5)).tracking(1.4)
                }
            }
        case .ellipsis:
            Menu {
                Button("Settings…", action: onSettings)
                Divider()
                Button("Quit Usage", action: onQuit)
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .light))
                    .foregroundStyle(Brand.muted)
                    .frame(minWidth: 22, minHeight: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Settings and Quit")
        }
    }
}

extension Brand {
    /// A dot between grey words: dimmer than the words, still visible.
    static let hairlineInk = Color(white: 0.4)
}
