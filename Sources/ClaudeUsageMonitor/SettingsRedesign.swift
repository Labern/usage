import SwiftUI
import AppKit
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

struct ParadoxSettingsView: View {
    @Binding var settings: AppSettings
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
                row("Theme") {
                    BrandSegment(options: AppTheme.allCases, label: { $0.label }, selection: bind(\.theme))
                }
                row("Layout") {
                    BrandSegment(options: AppLayout.allCases, label: { $0 == .minimalist ? "Minimal" : $0.label },
                                 selection: bind(\.layout))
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
                row("Last turn", detail: "+0.41%") { BrandSwitch(isOn: bind(\.showLastTurn), label: "Last turn") }
                row("Next session", detail: "New session at 23:29") {
                    BrandSwitch(isOn: bind(\.showNextSession), label: "Next session")
                }
                row("Pie icon") { BrandSwitch(isOn: bind(\.showPieIcon), label: "Pie icon") }
                row("Separator") {
                    BrandSegment(options: SeparatorStyle.allCases, label: { $0.glyph }, selection: bind(\.separatorStyle), size: 16)
                }
            }

            section("Claude") {
                row("⇧⌘N opens a new window", detail: "While Claude is in front") {
                    BrandSwitch(isOn: bind(\.newClaudeWindowShortcut, then: onShortcutChange), label: "New Claude window shortcut")
                }
            }

            section("Startup") {
                row("Open at login") {
                    BrandSwitch(isOn: bind(\.launchAtLogin, then: onLoginChange), label: "Open at login")
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.top, 26)
        .padding(.bottom, 30)
        .frame(width: 420)
        .background(Brand.ground)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title.uppercased()).font(Brand.sans(9.5)).tracking(1.4).foregroundStyle(Brand.muted)
            content()
        }
        .padding(.top, 22)
        .overlay(alignment: .top) { Rectangle().fill(Brand.hairline).frame(height: 1) }
        .padding(.top, 24)
    }

    private func row<Control: View>(_ label: String, detail: String? = nil, @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(Brand.sans(13)).foregroundStyle(Brand.ink)
                if let detail {
                    Text(detail).font(Brand.sans(11)).foregroundStyle(Brand.muted)
                }
            }
            Spacer(minLength: 12)
            control()
        }
        .frame(minHeight: 22)
    }
}

/// The redesign with sample settings, for the mock-ups.
struct SettingsSample: View {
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
        ParadoxSettingsView(settings: $settings, menuBarText: "91%  ›  New session at 23:29", percent: 91)
    }
}
