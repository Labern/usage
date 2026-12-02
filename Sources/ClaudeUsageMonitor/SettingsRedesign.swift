import SwiftUI
import AppKit
import ServiceManagement
import UsageCore

// MARK: - Settings, in the ★★★★★ × PARADOX hand
//
// Black ground, Graphik, one grey, hairlines. Every row is a label on the
// left and its control on the right edge, so the controls form one column.
// The quick presets are gone: three switches say the same thing with less.

/// Text options in a row. The chosen one is white with a hairline under it;
/// the hairline slides to a new choice.
struct BrandSegment<T: Hashable>: View {
    let options: [T]
    let label: (T) -> String
    @Binding var selection: T
    var size: CGFloat = 12
    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 16) {
            ForEach(options, id: \.self) { option in
                let chosen = option == selection
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86)) {
                        selection = option
                    }
                } label: {
                    VStack(spacing: 5) {
                        Text(label(option))
                            .font(Brand.sans(size))
                            .foregroundStyle(chosen ? Brand.ink : Brand.muted)
                            .fixedSize()
                        ZStack {
                            Rectangle().fill(Color.clear).frame(height: 1)
                            if chosen {
                                Rectangle().fill(Brand.ink).frame(height: 1)
                                    .matchedGeometryEffect(id: "rule", in: ns)
                            }
                        }
                    }
                    .fixedSize()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}

/// A small switch: hairline when off, white when on.
struct BrandSwitch: View {
    @Binding var isOn: Bool
    let label: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.8)) { isOn.toggle() }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule().fill(isOn ? Brand.ink : Color.clear)
                Capsule().strokeBorder(isOn ? Brand.ink : Brand.hairlineInk, lineWidth: 1)
                Circle()
                    .fill(isOn ? Brand.ground : Brand.muted)
                    .frame(width: 10, height: 10)
                    .padding(.horizontal, 3)
            }
            .frame(width: 28, height: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(isOn ? "On" : "Off"))
    }
}

/// Mock-up mark-up: rows a proposal would add, or take away and why.
enum SettingsProposal { case none, add, remove }

struct ParadoxSettingsView: View {
    @Binding var settings: AppSettings
    var proposal: SettingsProposal = .none
    /// What the menu bar shows with these settings.
    let menuBarText: String
    let percent: Double
    var onChange: () -> Void = {}
    var onShortcutChange: (Bool) -> Void = { _ in }
    var onLoginChange: (Bool) -> Void = { _ in }

    private func bind<T>(_ keyPath: WritableKeyPath<AppSettings, T>, then: ((T) -> Void)? = nil) -> Binding<T> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { value in
                settings[keyPath: keyPath] = value
                onChange()
                then?(value)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings").font(Brand.title(26)).foregroundStyle(Brand.ink)

            section("Appearance") {
                row("Theme", cut: "The ★★★★★ layouts are always black. Only Full and Minimal use it.") {
                    BrandSegment(options: AppTheme.allCases, label: { $0.label }, selection: bind(\.theme))
                }
                row("Layout") {
                    BrandSegment(options: AppLayout.allCases, label: { $0 == .minimalist ? "Minimal" : $0.label },
                                 selection: bind(\.layout))
                }
                row("Size") { TextScaleSlider(scale: bind(\.textScale), compact: true) }
                if proposal == .remove {
                    note("Full and Minimal could go too: the old designs, kept only for the old look.")
                }
            }

            section("Menu bar") {
                // What the menu bar will show, drawn as the menu bar draws it.
                HStack(spacing: 6) {
                    Spacer()
                    if settings.showPieIcon {
                        MenuBarPieIcon(percent: percent).frame(width: 14, height: 14)
                    }
                    if !menuBarText.isEmpty {
                        Text(menuBarText).font(.system(size: 13)).foregroundStyle(Brand.ink).lineLimit(1)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(Color(white: 0.09))
                .padding(.bottom, 6)

                row("Percentage") { BrandSwitch(isOn: bind(\.showPercent), label: "Percentage") }
                row("Last turn", detail: "+0.41%", cut: "Too small to read in the menu bar; the popover lists every turn.") { BrandSwitch(isOn: bind(\.showLastTurn), label: "Last turn") }
                row("Next session", detail: "New session at 23:29") {
                    BrandSwitch(isOn: bind(\.showNextSession), label: "Next session")
                }
                row("Pie icon") { BrandSwitch(isOn: bind(\.showPieIcon), label: "Pie icon") }
                row("Separator", cut: "Four near-identical marks for a gap most people never notice. Keep ›.") {
                    BrandSegment(options: SeparatorStyle.allCases, label: { $0.glyph }, selection: bind(\.separatorStyle), size: 16)
                }
            }

            if proposal == .add {
                section("Alerts", isNew: true) {
                    row("Warn me at", detail: "A notification before the session runs out") {
                        BrandSegment(options: [70, 80, 90], label: { "\($0)%" }, selection: .constant(80))
                    }
                    row("When I run out", detail: "Tell me Claude is wrapping up, and when it resets") {
                        BrandSwitch(isOn: .constant(true), label: "When I run out")
                    }
                    row("New in Claude Code", detail: "Report new features found in Claude Code") {
                        BrandSwitch(isOn: .constant(true), label: "New in Claude Code")
                    }
                }
            }

            section("Claude") {
                row("⇧⌘N opens a new window", detail: "Inside Claude") {
                    BrandSwitch(isOn: bind(\.newClaudeWindowShortcut, then: onShortcutChange), label: "New Claude window shortcut")
                }
                if proposal == .add {
                    row("⌘E opens Usage", detail: "Choose the key that opens this popover", isNew: true) {
                        Text("⌘E").font(Brand.sans(12)).foregroundStyle(Brand.ink)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .overlay(Rectangle().strokeBorder(Brand.hairlineInk, lineWidth: 1))
                    }
                }
            }

            section("Startup") {
                row("Open at login") {
                    BrandSwitch(isOn: bind(\.launchAtLogin, then: onLoginChange), label: "Open at login")
                }
            }
        }
        .padding(.horizontal, 28)
        // Room for the window's close button, which floats over the content.
        .padding(.top, 40)
        .padding(.bottom, 30)
        .frame(width: 420)
        .background(Brand.ground)
    }

    private func newTag() -> some View {
        Text("NEW").font(Brand.sans(8.5)).tracking(1.2).foregroundStyle(Brand.ground)
            .padding(.horizontal, 5).padding(.vertical, 2).background(Brand.ink)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(Brand.sans(11)).foregroundStyle(Brand.muted).italic()
            .fixedSize(horizontal: false, vertical: true)
    }

    private func section<Content: View>(_ title: String, isNew: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Text(title.uppercased()).font(Brand.sans(9.5)).tracking(1.4).foregroundStyle(Brand.muted)
                if isNew { newTag() }
            }
            content()
        }
        .padding(.top, 22)
        .overlay(alignment: .top) { Rectangle().fill(Brand.hairline).frame(height: 1) }
        .padding(.top, 24)
    }

    @ViewBuilder
    private func row<Control: View>(_ label: String, detail: String? = nil, cut: String? = nil, isNew: Bool = false,
                                    @ViewBuilder control: () -> Control) -> some View {
        let cutting = proposal == .remove && cut != nil
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(label).font(Brand.sans(13)).foregroundStyle(Brand.ink).strikethrough(cutting)
                        if isNew { newTag() }
                    }
                    if let detail {
                        Text(detail).font(Brand.sans(11)).foregroundStyle(Brand.muted)
                    }
                }
                Spacer(minLength: 12)
                control()
            }
            .opacity(cutting ? 0.3 : 1)
            if cutting, let cut { note("Remove: " + cut) }
        }
        .frame(minHeight: 22)
    }
}

/// The redesign with sample settings, for the mock-ups.
struct SettingsSample: View {
    var proposal: SettingsProposal = .none
    @State private var settings: AppSettings = {
        var s = AppSettings()
        s.theme = .paradox
        s.layout = .paradox
        s.showPercent = true
        s.showLastTurn = false
        s.showNextSession = true
        s.showPieIcon = true
        s.separatorStyle = .chevron
        s.newClaudeWindowShortcut = true
        s.launchAtLogin = true
        return s
    }()

    var body: some View {
        ParadoxSettingsView(settings: $settings, proposal: proposal, menuBarText: "91%  ›  New session at 23:29", percent: 91)
    }
}

/// "Size": the whole popover from 85% to 130% (the size Labern liked in the
/// mock-ups), in steps of 5; 100% is the design size. Small and large "Aa" at
/// the ends, the value as a percentage.
struct TextScaleSlider: View {
    @Binding var scale: Double
    var compact = false

    var body: some View {
        HStack(spacing: 10) {
            if !compact {
                Text("Size").font(.system(size: 13)).foregroundStyle(.white.opacity(0.9))
                Spacer(minLength: 8)
            }
            Text("Aa").font(.system(size: 10)).foregroundStyle(Brand.muted)
            Slider(value: $scale, in: 0.85...1.3, step: 0.05)
                .controlSize(.small)
                .tint(Brand.ink)
                .frame(width: compact ? 120 : 160)
            Text("Aa").font(.system(size: 15)).foregroundStyle(Brand.muted)
            Text("\(Int((scale * 100).rounded()))%").font(.system(size: 11)).monospacedDigit()
                .foregroundStyle(Brand.muted).frame(width: 36, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Popover size"))
    }
}

/// The live Settings window's content: the redesign, wired to the monitor.
struct LiveSettingsView: View {
    @ObservedObject var monitor: UsageMonitor

    var body: some View {
        ParadoxSettingsView(
            settings: $monitor.settings,
            menuBarText: monitor.menuBarText,
            percent: monitor.estimatedPercent,
            onChange: { monitor.persistSettings() },
            onShortcutChange: { on in
                ClaudeNewWindowShortcut.apply(enabled: on)
                monitor.onNewClaudeWindowShortcutChanged?()
                if on { ClaudeNewWindowShortcut.hasAccessibility(prompt: true) }
            },
            onLoginChange: { on in
                if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
            }
        )
    }
}
