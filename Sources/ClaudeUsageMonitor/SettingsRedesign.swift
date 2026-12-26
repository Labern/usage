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
/// How every choice in Settings is drawn. Segmented hairline is live
/// (Labern, 2026-12-03: "absolutely brilliant"); underline is kept to switch back.
enum ChoiceLook { case segmented, underline }

struct BrandSegment<T: Hashable>: View {
    static var look: ChoiceLook { .underline }   // segmented rolled back, 2026-12-03
    /// Every cell is this wide, so controls line up down the right edge and
    /// their dividers fall in the same columns row after row.
    static var cellWidth: CGFloat { 76 }

    let options: [T]
    let label: (T) -> String
    @Binding var selection: T
    var size: CGFloat = 14
    /// Narrower cells for single glyphs (the separator).
    var cell: CGFloat? = nil
    @Namespace private var ns
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func choose(_ option: T) {
        // The one already chosen: nothing to do. ("Minimalist" clicked again used to
        // write its default layout over Centred.)
        guard option != selection else { return }
        withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.88)) { selection = option }
    }

    var body: some View {
        switch Self.look {
        case .segmented: segmented
        case .underline: underline
        }
    }

    /// One hairline box; the chosen cell is solid white with black type, and
    /// the white slides to a new choice.
    private var segmented: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, option in
                let chosen = option == selection
                Button { choose(option) } label: {
                    Text(label(option))
                        .font(Brand.sans(size - 1))
                        .foregroundStyle(chosen ? Brand.ground : Brand.muted)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .frame(width: cell ?? Self.cellWidth, height: 28)
                        .background {
                            if chosen { Rectangle().fill(Brand.ink).matchedGeometryEffect(id: "fill", in: ns) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                if i < options.count - 1 {
                    Rectangle().fill(Brand.hairlineInk).frame(width: 1, height: 28)
                }
            }
        }
        .overlay(Rectangle().strokeBorder(Brand.hairlineInk, lineWidth: 1))
        .fixedSize()
    }

    private var underline: some View {
        HStack(spacing: 16) {
            ForEach(options, id: \.self) { option in
                let chosen = option == selection
                Button { choose(option) } label: {
                    VStack(spacing: 5) {
                        Text(label(option)).font(Brand.sans(size))
                            .foregroundStyle(chosen ? Brand.ink : Brand.muted).fixedSize()
                        ZStack {
                            Rectangle().fill(Color.clear).frame(height: 1)
                            if chosen { Rectangle().fill(Brand.ink).frame(height: 1).matchedGeometryEffect(id: "rule", in: ns) }
                        }
                    }
                    .fixedSize().contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }
}

/// A small switch: hairline when off, white when on.
/// An on/off setting as two words, On | Off, the chosen one white with a
/// hairline under it (the same control as every other choice in Settings).
/// The capsule switch is gone: Labern, 2026-12-03, "get rid of the switch. I can't stand it."
struct BrandSwitch: View {
    @Binding var isOn: Bool
    let label: String

    var body: some View {
        BrandSegment(options: [true, false], label: { $0 ? "On" : "Off" }, selection: $isOn)
            .accessibilityLabel(Text(label))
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
    /// What "Next session" adds to the menu bar: the week's reset on a plan without a session.
    var nextSessionExample = "New session at 23:29"
    var onChange: () -> Void = {}
    var onLoginChange: (Bool) -> Void = { _ in }
    var onAPICreditsChange: (Bool) -> Void = { _ in }
    var onClose: () -> Void = {}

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

    /// Legacy = the app as it was before the ★★★★★ design (gradient, full
    /// layout); Minimalist = the ★★★★★ design, Full or Centred.
    private var styleBinding: Binding<AppStyle> {
        Binding(
            get: { AppStyle(settings.layout) },
            set: { style in
                switch style {
                case .legacy: settings.theme = .legacy; settings.layout = .full
                case .minimalist: settings.theme = .paradox; settings.layout = .paradox
                }
                onChange()
            }
        )
    }

    private var lookBinding: Binding<Look> {
        Binding(
            get: { Look(settings.layout) },
            set: { look in
                switch look {
                case .legacy: settings.theme = .legacy; settings.layout = .full
                case .minimalist: settings.theme = .paradox; settings.layout = .paradox
                case .centred: settings.theme = .paradox; settings.layout = .paradoxCentred
                }
                onChange()
            }
        )
    }

    private var minimalBinding: Binding<MinimalLayout> {
        Binding(
            get: { settings.layout == .paradoxCentred ? .centred : .full },
            set: { choice in
                settings.layout = choice == .centred ? .paradoxCentred : .paradox
                onChange()
            }
        )
    }

    /// The chosen separator, so each detail reads as the piece it adds to the menu bar.
    private var sepGlyph: String { settings.separatorStyle.glyph }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // On the title's baseline: Feedback and Manual read as one line with "Settings".
            HStack(alignment: .firstTextBaseline) {
                Text("Settings").font(Brand.title(30)).foregroundStyle(Brand.ink)
                Spacer()
                // Feedback and Manual on the right, a clear gap before the ×.
                HStack(spacing: 18) {
                    QuietLink(symbol: "bubble.left", title: "Feedback", size: 13) { FeedbackManualWindows.shared.openFeedback() }
                        .help("Report a bug, suggest an idea, or say what's working well")
                    QuietLink(symbol: "book", title: "Manual", size: 13) { FeedbackManualWindows.shared.openManual() }
                        .help("How Usage works")
                }
                .padding(.trailing, 22)
                CloseButton(action: onClose)
                    // The × has no text: centre it on the title's letters, not its baseline.
                    .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 8 }
            }

            section("Appearance") {
                // Controls on the right, like every other row.
                row("Style") {
                    BrandSegment(options: AppStyle.allCases, label: { $0.label }, selection: styleBinding)
                }
                if AppStyle(settings.layout) == .minimalist {
                    row("Layout") {
                        BrandSegment(options: MinimalLayout.allCases, label: { $0.label }, selection: minimalBinding)
                    }
                }
                row("Size") { TextScaleSlider(scale: bind(\.textScale), compact: true) }
                row("Plan") {
                    BrandSegment(options: PlanPosition.allCases, label: { $0.label }, selection: bind(\.planPosition))
                }
                row("Decimals", detail: "78.1% instead of 79%") {
                    BrandSwitch(isOn: bind(\.showDecimals), label: "Decimals")
                }
            }
            .animation(.easeOut(duration: 0.2), value: settings.layout)

            // What the popover lists beside the wheel, each shown or hidden (Minimalist only).
            if AppStyle(settings.layout) == .minimalist {
                section("Details") {
                    row("Predicted token burn") {
                        BrandSegment(options: [true, false], label: { $0 ? "Show" : "Hide" }, selection: bind(\.showBurn))
                    }
                    if settings.layout == .paradoxCentred {      // Model Usage is a Centred-only choice
                        row("Model Usage") {
                            BrandSegment(options: [true, false], label: { $0 ? "Show" : "Hide" }, selection: bind(\.showModelUsage))
                        }
                    }
                    row("Reset Tokens") {
                        BrandSegment(options: [true, false], label: { $0 ? "Show" : "Hide" }, selection: bind(\.showResets))
                    }
                }
            }

            section("Menu bar") {
                // The menu bar item itself, drawn by the same code as the real one.
                MenuBarReplica(settings: settings, menuBarText: menuBarText, percent: percent)
                    .padding(.bottom, 6)

                // Presets: a look plus sensible values for the options below.
                PresetPicker(selection: settings.activePreset) { look in settings.apply(preset: look); onChange() }
                    .padding(.bottom, 4)

                // Top to bottom in the order they read left to right in the menu bar.
                row("Icon") {
                    BrandSegment(options: MenuIcon.allCases, label: { $0.label }, selection: bind(\.menuIcon))
                }
                if settings.menuIcon == .pie {
                    row("Pie colour") {
                        BrandSegment(options: PieColour.allCases, label: { $0.label }, selection: bind(\.pieColour))
                    }
                }
                row("Percentage") { BrandSwitch(isOn: bind(\.showPercent), label: "Percentage") }
                row("Last turn", detail: "\(sepGlyph) +0.41% last turn", cut: "Too small to read in the menu bar; the popover lists every turn.") { BrandSwitch(isOn: bind(\.showLastTurn), label: "Last turn") }
                row("Next session", detail: "\(sepGlyph) \(nextSessionExample)") {
                    BrandSwitch(isOn: bind(\.showNextSession), label: "Next session")
                }
                row("Separator", cut: "Four near-identical marks for a gap most people never notice. Keep ›.") {
                    BrandSegment(options: SeparatorStyle.allCases, label: { $0.glyph }, selection: bind(\.separatorStyle), size: 16, cell: 38)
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


            section("Developer") {
                row("Developer mode", detail: "Shows Credits left, e.g. £11.50/£50") {
                    BrandSwitch(isOn: bind(\.showCredits), label: "Developer mode")
                }
                row("API Credits", detail: "Shows API credit left, e.g. $42.50/$50") {
                    BrandSwitch(isOn: bind(\.showAPICredits, then: onAPICreditsChange), label: "API Credits")
                }
            }

            section("Startup") {
                row("Open at login") {
                    BrandSwitch(isOn: bind(\.launchAtLogin, then: onLoginChange), label: "Open at login")
                }
            }

            // The very bottom: Feedback and the Manual, as in Focus.
            Color.clear.frame(height: 4)
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)                       // the same top margin as "Usage" in the popover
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
                Text(title.uppercased()).font(Brand.sans(10.5)).tracking(1.4).foregroundStyle(Brand.muted)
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
                        Text(label).font(Brand.sans(15)).foregroundStyle(Brand.ink).strikethrough(cutting)
                        if isNew { newTag() }
                    }
                    if let detail {
                        Text(detail).font(Brand.sans(12.5)).foregroundStyle(Brand.muted)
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
    @State private var settings: AppSettings

    init(proposal: SettingsProposal = .none, preset: MenuBarLook? = nil, tweak: ((inout AppSettings) -> Void)? = nil) {
        self.proposal = proposal
        var s = AppSettings()
        s.theme = .paradox; s.layout = .paradox; s.launchAtLogin = true
        s.apply(preset: preset ?? .classic)
        tweak?(&s)
        _settings = State(initialValue: s)
    }

    /// The same text the menu bar builds, from these settings (sample figures).
    private var sampleText: String {
        var parts: [String] = []
        if settings.showPercent { parts.append("91%") }
        if settings.showLastTurn { parts.append("+0.41% last turn") }
        if settings.showNextSession { parts.append("New session at 23:29") }
        if parts.isEmpty && !settings.showPieIcon { parts.append("91%") }
        return parts.joined(separator: menuBarSeparator(settings.separatorStyle))
    }

    var body: some View {
        ParadoxSettingsView(settings: $settings, proposal: proposal, menuBarText: sampleText, percent: 91)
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
            BrandSlider(value: $scale, range: 0.85...1.3, step: 0.05)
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
    var onClose: () -> Void = {}
    /// The window scrolls the page when the screen is shorter than it; the
    /// off-screen height measurement uses the bare page.
    var scrolls = true

    var body: some View {
        Group {
            if scrolls { ScrollView(.vertical, showsIndicators: false) { page } } else { page }
        }
        .onExitCommand(perform: onClose)                              // Esc closes it
        // The title bar is hidden: don't keep its height as empty space above the page.
        .ignoresSafeArea(.container, edges: .top)
        // Pinned to the top, so the page never re-centres while the window catches up.
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var page: some View {
        ParadoxSettingsView(
            settings: $monitor.settings,
            menuBarText: monitor.menuBarText,
            percent: monitor.estimatedPercent,
            nextSessionExample: monitor.hasSession ? "New session at 23:29"
                : "Resets \(monitor.weeklyResetText ?? "Tue 11:00")",
            onChange: { monitor.persistSettings() },
            onLoginChange: { on in
                if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
            },
            onAPICreditsChange: { on in if on { monitor.apiCreditsTurnedOn() } },
            onClose: onClose
        )
    }
}

// MARK: - Appearance choices

/// The two styles Settings offers. Stored as `AppSettings.layout` (and theme).
enum AppStyle: CaseIterable, Hashable {
    case legacy, minimalist

    init(_ layout: AppLayout) {
        self = (layout == .paradox || layout == .paradoxCentred) ? .minimalist : .legacy
    }

    var label: String { self == .legacy ? "Legacy" : "Minimalist" }
}

/// The Minimalist style's two layouts.
enum MinimalLayout: CaseIterable, Hashable {
    case full, centred
    var label: String { self == .full ? "Classic" : "Centred" }
}

/// A hairline track, white up to the value, a small white knob. Drag or
/// click anywhere on it; it snaps to `step`. Arrow keys work through the
/// accessibility adjustable action.
struct BrandSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let f = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            ZStack(alignment: .leading) {
                Rectangle().fill(Brand.hairlineInk).frame(height: 1)
                Rectangle().fill(Brand.ink).frame(width: w * f, height: 1)
                Circle().fill(Brand.ink).frame(width: 10, height: 10)
                    .offset(x: w * f - 5)
            }
            .frame(height: geo.size.height)
            // AppKit takes the mouse here, so a drag on the slider never moves
            // the window (Settings can be dragged by its background elsewhere).
            .overlay(SliderMouseArea { fraction in
                let raw = range.lowerBound + Double(fraction) * (range.upperBound - range.lowerBound)
                let snapped = ((raw / step).rounded() * step * 1000).rounded() / 1000   // 0.85, not 0.8500000000000001
                let clamped = min(max(snapped, range.lowerBound), range.upperBound)
                if abs(clamped - value) > 0.0001 { value = clamped }
            })
        }
        .frame(height: 16)
        .accessibilityElement()
        .accessibilityValue(Text("\(Int((value * 100).rounded()))%"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = min(((value + step) * 1000).rounded() / 1000, range.upperBound)
            case .decrement: value = max(((value - step) * 1000).rounded() / 1000, range.lowerBound)
            @unknown default: break
            }
        }
    }
}

/// The menu bar item exactly as Usage draws it: the same pie bitmap
/// (renderPieIconImage) and the same title string in the menu bar's own font,
/// centred on a strip the height and colour of the menu bar.
struct MenuBarReplica: View {
    let settings: AppSettings
    let menuBarText: String
    let percent: Double
    var resetsAt: Date? = nil

    private var title: String {
        settings.showPieIcon ? menuBarSeparator(settings.separatorStyle) + menuBarText : menuBarText
    }

    var body: some View {
        let content = MenuBarContent.make(look: settings.menuBarLook, settings: settings, percent: percent,
                                          resetsAt: resetsAt ?? sharedMonitor.syncState.sessionResetsAt, classicTitle: title,
                                          menuBarText: menuBarText)
        HStack(spacing: 2) {
            if let img = content.image(percent: percent) { Image(nsImage: img) }
            if settings.menuBarLook == .classic {
                Text(title).font(Font(NSFont.menuBarFont(ofSize: 0))).foregroundStyle(Color(white: 0.92))
            } else {
                content.text
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 24)
        .background(Color(white: 0.06))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Menu bar preview"))
    }
}

/// A quiet ×: grey, white under the pointer, a 28 pt target. The same mark as
/// Focus's feedback card.
struct CloseButton: View {
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 15, weight: .medium))
                .foregroundStyle(Brand.ink.opacity(hover ? 1 : 0.85))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Close")
        .accessibilityLabel(Text("Close"))
        .onHover { h in withAnimation(.easeOut(duration: 0.18)) { hover = h } }
    }
}

/// The three looks Settings offers, in one row.
enum Look: CaseIterable, Hashable {
    case legacy, minimalist, centred
    init(_ layout: AppLayout) {
        switch layout {
        case .paradox: self = .minimalist
        case .paradoxCentred: self = .centred
        default: self = .legacy
        }
    }
    var label: String {
        switch self { case .legacy: "Legacy"; case .minimalist: "Minimalist"; case .centred: "Centred" }
    }
}

/// Catches clicks and drags for a slider in AppKit: reports where along the
/// width the pointer is (0…1), and refuses to let the drag move the window.
struct SliderMouseArea: NSViewRepresentable {
    let onChange: (CGFloat) -> Void

    final class AreaView: NSView {
        var onChange: (CGFloat) -> Void = { _ in }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        private func report(_ event: NSEvent) {
            let x = convert(event.locationInWindow, from: nil).x
            onChange(min(max(x / max(bounds.width, 1), 0), 1))
        }
        override func mouseDown(with event: NSEvent) { report(event) }
        override func mouseDragged(with event: NSEvent) { report(event) }
    }

    func makeNSView(context: Context) -> AreaView {
        let v = AreaView(); v.onChange = onChange; return v
    }
    func updateNSView(_ v: AreaView, context: Context) { v.onChange = onChange }
}


/// One option in the debug picker: the whole cell is the click target.
struct DebugChoice: View {
    let title: String, chosen: Bool, action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Circle().fill(chosen ? Brand.ink : Color.clear)
                    .overlay(Circle().strokeBorder(chosen ? Brand.ink : Brand.hairlineInk, lineWidth: 1))
                    .frame(width: 8, height: 8)
                Text(title).font(Brand.sans(13)).foregroundStyle(chosen ? Brand.ink : Brand.muted)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The menu bar presets: a two-column grid of dot + word cells, full width,
/// like the old debug picker (without its box). Choosing one sets the look
/// and sensible values for the options below.
struct PresetPicker: View {
    /// nil = Custom: an option below was changed after choosing a preset.
    let selection: MenuBarLook?
    let choose: (MenuBarLook) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Preset").font(Brand.sans(15)).foregroundStyle(Brand.ink)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16, alignment: .leading),
                                GridItem(.flexible(), spacing: 16, alignment: .leading)],
                      alignment: .leading, spacing: 4) {
                ForEach(MenuBarLook.allCases, id: \.self) { look in
                    DebugChoice(title: look.label, chosen: look == selection) { choose(look) }
                        .accessibilityAddTraits(look == selection ? .isSelected : [])
                }
                // The sixth cell: shown once you've changed an option by hand.
                if selection == nil {
                    DebugChoice(title: "Custom", chosen: true) {}
                        .allowsHitTesting(false)
                        .help("You've changed an option below. Choose a preset to start again from it.")
                        .accessibilityAddTraits(.isSelected)
                }
            }
        }
    }
}
