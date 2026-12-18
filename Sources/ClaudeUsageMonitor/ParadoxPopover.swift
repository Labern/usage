import SwiftUI
import AppKit
import UsageCore

// MARK: - ★★★★★ × PARADOX tokens
//
// The brand's own values, resolved in one place: pure black ground, white ink,
// one grey, one hairline; Graphik for everything that isn't the gauge. No
// accent colour anywhere outside the ring.

enum Brand {
    static let ground = Color.black
    static let ink = Color.white
    static let muted = Color(white: 0.65)       // #a6a6a6
    static let hairline = Color(white: 0.165)   // #2a2a2a

    /// Graphik when the Mac has it, the system face when it doesn't.
    static func sans(_ size: CGFloat, medium: Bool = false) -> Font {
        let name = medium ? "Graphik-Medium" : "Graphik-Regular"
        if NSFont(name: name, size: size) != nil { return .custom(name, fixedSize: size) }
        return .system(size: size, weight: medium ? .medium : .regular)
    }

    /// The face for the title. Canela Regular; the mock-ups try the others.
    nonisolated(unsafe) static var titleFace = "Canela-Regular"
    static func title(_ size: CGFloat) -> Font {
        if NSFont(name: titleFace, size: size) != nil { return .custom(titleFace, fixedSize: size) }
        return serif(size)
    }

    /// Canela: the logo's TM.
    static func serif(_ size: CGFloat) -> Font {
        if NSFont(name: "Canela-Regular", size: size) != nil { return .custom("Canela-Regular", fixedSize: size) }
        return .system(size: size, design: .serif)
    }

    /// A vector from the bundle's Resources (or ./Resources for a raw
    /// `swift run`), as a template so one colour tints it.
    static func image(_ name: String) -> NSImage? {
        let url = Bundle.main.url(forResource: name, withExtension: "svg")
            ?? URL(fileURLWithPath: "Resources/\(name).svg")
        guard let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        return image
    }
}

/// The one-line mark, the version for white on black, from the brand kit's
/// own outlines. The TM is the letters "TM" in Canela at one fifth of the
/// PARADOX size, cap top on PARADOX's cap line, as in the original artwork.
struct ParadoxMark: View {
    var width: CGFloat = 150
    private static let image = Brand.image("paradox-horizontal")

    var body: some View {
        // The artwork's tight box is 1056 × 93.333 units; PARADOX is set at 100.
        let k = width / 1056
        if let image = Self.image {
            Image(nsImage: image)
                .resizable()
                .frame(width: width, height: 93.333 * k)
                .foregroundStyle(Brand.ink)
                .overlay(alignment: .topLeading) {
                    Text("TM")
                        .font(Brand.serif(20 * k))
                        .foregroundStyle(Brand.ink)
                        .fixedSize()
                        .offset(x: width + 5 * k, y: 8.4 * k)
                }
                .accessibilityLabel(Text("★★★★★ × PARADOX™"))
        } else {
            Text("★★★★★ × PARADOX™").font(Brand.sans(12)).foregroundStyle(Brand.ink)
        }
    }
}

/// "claude-fable-5-2" → "Fable 5.2". Date stamps on the end are dropped.
func prettyModelName(_ raw: String) -> String {
    var parts = raw.replacingOccurrences(of: "claude-", with: "").split(separator: "-").map(String.init)
    parts.removeAll { $0.count >= 8 && Int($0) != nil }
    let words = parts.filter { Int($0) == nil }.map { $0.prefix(1).uppercased() + $0.dropFirst() }
    let numbers = parts.filter { Int($0) != nil }
    return (words + (numbers.isEmpty ? [] : [numbers.joined(separator: ".")])).joined(separator: " ")
}

// MARK: - What the popover shows

struct ParadoxPopoverData {
    struct Turn: Identifiable {
        let id: String
        let model: String
        let ago: String
        let impact: String?
    }
    var percent: Double
    var newSession: String?
    /// How long until the new session, e.g. "48 min".
    var sessionIn: String?
    var weekly: Double?
    var top: Double?
    /// The top model's own weekly allowance is spent: when it comes back ("Mon 11:00",
    /// or "" if unknown). The row then says "Out" in place of its %.
    var topOut: String? = nil
    var topOutLine: String? { topOut.map { $0.isEmpty ? "Out" : "Out · \($0)" } }
    var turns: [Turn]
    /// Set only when it's needed: not connected yet, or the last sync failed.
    var connectTitle: String?
    /// Out of usage: what to tell the user.
    var limit: LimitNoticeData? = nil
    /// Predicted usage burn: when the session runs out, and how long until then.
    var burnAt: String? = nil
    var burnIn: String? = nil
    /// Limit resets left, when there are any, and what they are (shown on hover).
    var resets: Int? = nil
    var resetsDetail: String? = nil
    /// Developer mode: usage credits remaining, "£11.50/£50" or "Off".
    var credits: String? = nil
    /// Settings › API Credits: the Console's balance, "$42.50/$50", or "Sign in".
    var apiCredits: String? = nil
    var apiSignIn = false
    /// No session running: the last one ended and claude.ai starts the next
    /// with your next message. The 0% is real, so say why it's 0.
    var noSession = false
    /// The plan's name, beside the title ("Ultra", "Max").
    var plan: String? = nil
    /// The plan has no five-hour session (Ultra): the wheel is the week.
    var weekOnly = false
    /// When the week resets ("Mon 11:00") and how long until then.
    var weekResets: String? = nil
    var weekResetsIn: String? = nil
    /// The weekly limit is used up: the wheel says when it resets, not 0%.
    var weekOut = false
    /// Settings › Appearance › Decimals.
    var decimals = false
    /// Settings › Appearance › Plan.
    var planPosition: PlanPosition = .underTitle
    var planUnderTitle: String? { planPosition == .underTitle ? plan : nil }
    var planUnderWheel: String? { planPosition == .underWheel ? plan : nil }

    static let sample = ParadoxPopoverData(
        percent: 91,
        newSession: "23:29",
        sessionIn: "48 min",
        weekly: 20,
        top: 20,
        turns: [
            .init(id: "1", model: "Fable 5.2", ago: "12s ago", impact: "+0.41%"),
            .init(id: "2", model: "Fable 5.2", ago: "3 min ago", impact: "+1.12%"),
            .init(id: "3", model: "Sonnet 5.5", ago: "9 min ago", impact: "+0.08%"),
            .init(id: "4", model: "Fable 5.2", ago: "14 min ago", impact: "+0.67%"),
            .init(id: "5", model: "Haiku 5.5", ago: "21 min ago", impact: "<0.01%"),
        ],
        connectTitle: nil,
        burnAt: "21:40",
        burnIn: "2h 11m",
        resets: 3,
        resetsDetail: "1 full reset, until 10 Dec · 2 Fable resets, until 9 Mar"
    )
}

enum ParadoxVariant: String, CaseIterable {
    /// The original arrangement, set in the brand's type: gauge left, facts
    /// right, "Usage per turn" beneath, times in their own column.
    case classic
    /// The same, with each time sitting beside its figure instead.
    case classicRight
    /// Classic with the cog and Quit in the footer, opposite the mark.
    case classicFooter
    /// Classic with the cog and Quit just after the title.
    case classicTitle
    /// Classic with the Minimalist layout's footer: the bracketed lockup and
    /// the long legal line.
    case classicBracket
    /// Everything the classic layout shows, with the wheel centred and the
    /// session details centred beneath it.
    case centredStack
    /// The same, with the details beneath the wheel in two columns.
    case centredColumns
    case centred, split, bare

    var isClassic: Bool {
        [.classic, .classicRight, .classicFooter, .classicTitle, .classicBracket, .centredStack, .centredColumns].contains(self)
    }
}

// MARK: - The layout

/// Everything around the gauge. The ring and its number are `GaugeView`,
/// untouched.
struct ParadoxPopoverContent: View {
    let data: ParadoxPopoverData
    var variant: ParadoxVariant = .centred
    var onSettings: () -> Void = {}
    var onQuit: () -> Void = {}
    var onConnect: () -> Void = {}
    var onAPISignIn: () -> Void = {}
    var onMark: () -> Void = {}
    /// Test only: Feedback and Manual just above the branding.
    var feedbackManualAboveFooter = false

    @ViewBuilder
    private var notices: some View {
        // Just above the company branding.
        if let limit = data.limit {
            LimitNotice(notice: limit).padding(.top, 24)
        }
    }

    private static let year = Calendar.current.component(.year, from: Date())

    var body: some View {
        VStack(spacing: 0) {
            if variant.isClassic {
                classic
            } else {
                controls
            }
            switch variant {
            case .classic, .classicRight, .classicFooter, .classicTitle, .classicBracket, .centredStack, .centredColumns: EmptyView()
            case .centred: centred
            case .split: split
            case .bare: bare
            }
        }
        .padding(.horizontal, variant.isClassic ? 24 : 28)
        .padding(.top, variant.isClassic ? 22 : 16)
        .padding(.bottom, 24)
        .frame(width: variant.isClassic ? 400 : 360)
        .background(Brand.ground)
    }

    // MARK: pieces

    private var controls: some View {
        HStack {
            Spacer()
            PopoverControls(onSettings: onSettings, onQuit: onQuit)
        }
    }

    private var rule: some View {
        Rectangle().fill(Brand.hairline).frame(height: 1)
    }

    private var sessionLine: Text {
        Text("New session at \(data.newSession ?? "")").font(Brand.sans(13)).foregroundColor(Brand.ink)
    }

    private var weeklyLine: Text? {
        data.weekly.map { Text("Week " + percentText($0, decimals: data.decimals)).font(Brand.sans(12)).foregroundColor(Brand.muted) }
    }

    @ViewBuilder
    private var connect: some View {
        if let title = data.connectTitle {
            Button(title, action: onConnect)
                .font(Brand.sans(13, medium: true))
                .buttonStyle(.plain)
                .foregroundStyle(Brand.ink)
                .padding(.top, 16)
        }
    }

    private func turns(quiet: Bool) -> some View {
        VStack(spacing: 13) {
            ForEach(Array(data.turns.enumerated()), id: \.element.id) { index, turn in
                let ink = (!quiet || index == 0) ? Brand.ink : Brand.muted
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(turn.model).font(Brand.sans(13)).foregroundStyle(ink)
                    Text(turn.ago).font(Brand.sans(12)).foregroundStyle(Brand.muted)
                    Spacer()
                    Text(turn.impact ?? "—").font(Brand.sans(13)).monospacedDigit().foregroundStyle(ink)
                }
                .lineLimit(1)
            }
        }
    }

    private var legal: Text {
        Text("© \(String(Self.year)) PARADOXICA Ltd.").font(Brand.sans(10)).foregroundColor(Brand.muted)
    }

    // MARK: Classic — the original arrangement in the brand's type

    private func fact(_ label: String, _ value: String) -> Text {
        Text(label + " ").font(Brand.sans(13)).foregroundColor(Brand.muted)
            + Text(value).font(Brand.sans(13)).foregroundColor(Brand.ink)
    }

    private var classic: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                // Centred layouts set the title on the right.
                let titleRight = variant == .centredStack || variant == .centredColumns
                if titleRight { Spacer() }
                VStack(alignment: titleRight ? .trailing : .leading, spacing: 2) {
                    Text("Usage").font(Brand.title(26)).foregroundStyle(Brand.ink)
                    if let plan = data.planUnderTitle {
                        Text(plan).font(Brand.sans(13)).foregroundStyle(Brand.muted)
                    }
                }
                if variant == .classicTitle {
                    settingsAndQuit.padding(.leading, 4)
                }
                if !titleRight { Spacer() }
                if [.classic, .classicRight, .classicBracket].contains(variant) {
                    settingsAndQuit
                }
            }

            if variant == .centredStack || variant == .centredColumns {
                centredDetails.padding(.top, 30)
            } else {
            HStack(alignment: .center, spacing: 28) {
                VStack(spacing: 14) {
                GaugeView(percent: data.percent, decimals: data.decimals, resets: data.weekOut ? data.weekResets : nil, label: data.weekOnly ? "THIS WEEK" : "USED")
                    if let plan = data.planUnderWheel { planCaption(plan) }
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    if data.weekOut {
                        // The wheel already says when: here, only what happened and how long.
                        Text("Weekly limit reached").font(Brand.sans(13)).foregroundStyle(Brand.muted).fixedSize()
                        if let until = data.weekResetsIn {
                            Text(until).font(Brand.sans(22)).monospacedDigit().foregroundStyle(Brand.ink)
                                .padding(.top, 5)
                        }
                    } else if data.weekOnly, let time = data.weekResets {
                        Text("Week resets").font(Brand.sans(13)).foregroundStyle(Brand.muted)
                            .fixedSize()
                        Text(time).font(Brand.sans(22)).monospacedDigit().foregroundStyle(Brand.ink)
                            .padding(.top, 5)
                        if let until = data.weekResetsIn {
                            fact("In", until).padding(.top, 5)
                        }
                        if let burnAt = data.burnAt, data.weekOnly {
                            VStack(alignment: .trailing, spacing: 3) {
                                Text("Predicted token burn at").font(Brand.sans(13)).foregroundStyle(Brand.muted)
                                Text(burnAt).font(Brand.sans(13)).monospacedDigit().foregroundStyle(Brand.ink)
                            }
                            .fixedSize()
                            .padding(.top, 12)
                        }
                    } else if data.noSession {
                        Text("No session running").font(Brand.sans(13)).foregroundStyle(Brand.muted)
                        Text("Starts with your next message").font(Brand.sans(13)).foregroundStyle(Brand.ink)
                            .fixedSize().padding(.top, 5)
                    } else if let time = data.newSession {
                        Text("New session").font(Brand.sans(13)).foregroundStyle(Brand.muted)
                        Text(time).font(Brand.sans(22)).monospacedDigit().foregroundStyle(Brand.ink)
                            .padding(.top, 5)
                        if let until = data.sessionIn {
                            fact("In", until).padding(.top, 5)
                        }
                        if let burnAt = data.burnAt {
                            VStack(alignment: .trailing, spacing: 3) {        // two lines, right-aligned, like New session
                                Text("Predicted token burn at").font(Brand.sans(13)).foregroundStyle(Brand.muted)
                                Text(burnAt).font(Brand.sans(13)).monospacedDigit().foregroundStyle(Brand.ink)
                            }
                            .fixedSize()
                            .padding(.top, 12)
                        }
                    }
                    if let weekly = data.weekly, !data.weekOut {
                        fact("Weekly", percentText(weekly, decimals: data.decimals)).padding(.top, 20)
                    }
                    if let top = data.top {
                        fact("Top Model", data.topOut == nil ? percentText(top, decimals: data.decimals) : "Out").padding(.top, 7)
                        if let back = data.topOut, !back.isEmpty {
                            Text("Back \(back)").font(Brand.sans(13)).foregroundStyle(Brand.muted).padding(.top, 3)
                        }
                    }
                    if let resets = data.resets {
                        fact("Reset Tokens", "\(resets)").help(data.resetsDetail ?? "")
                            .padding(.top, hasModelUsage ? 7 : 20)
                    }
                    if let credits = data.credits {
                        fact("Credits", credits).padding(.top, hasModelUsage || data.resets != nil ? 7 : 20)
                    }
                    if let api = data.apiCredits {
                        fact("API Credits", api)
                            .onTapGesture { if data.apiSignIn { onAPISignIn() } }
                            .padding(.top, hasModelUsage || data.resets != nil || data.credits != nil ? 7 : 20)
                    }
                }
            }
            .padding(.top, 36)
            }

            if let title = data.connectTitle {
                Button(title, action: onConnect)
                    .font(Brand.sans(13, medium: true)).buttonStyle(.plain).foregroundStyle(Brand.ink)
                    .padding(.top, 18)
            }

            if !data.turns.isEmpty {
                rule.padding(.top, 28)
                Text("Usage per turn").font(Brand.sans(12)).foregroundStyle(Brand.muted).padding(.top, 20)
                // A grid, so every time starts on the same edge whatever the
                // model's name is.
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 13) {
                    ForEach(data.turns) { turn in
                        GridRow {
                            Text(turn.model).font(Brand.sans(13)).foregroundStyle(Brand.ink)
                            if variant == .classic {
                                Text(turn.ago).font(Brand.sans(12)).monospacedDigit().foregroundStyle(Brand.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                Text(turn.ago).font(Brand.sans(12)).monospacedDigit().foregroundStyle(Brand.muted)
                                    .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                            Text(turn.impact ?? "—").font(Brand.sans(13)).monospacedDigit().foregroundStyle(Brand.ink)
                                .gridColumnAlignment(.trailing)
                        }
                        .lineLimit(1)
                    }
                }
                .padding(.top, 14)
            }

            notices
            rule.padding(.top, 24)
            // Feedback and the Manual: under the rule, just above the branding.
            if feedbackManualAboveFooter { FeedbackManualRow().padding(.top, 16) }
            // Centred keeps the cog and Quit at the bottom right.
            if [.classicFooter, .centredStack, .centredColumns].contains(variant) {
                HStack(alignment: .center) {
                    Button(action: onMark) {
                        VStack(alignment: .leading, spacing: 7) {
                            ParadoxMark(width: 150)
                            legal
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("paradoxica.co.uk")
            .markLink()
                    Spacer()
                    settingsAndQuit
                }
                .padding(.top, 16)
            } else if variant == .classicBracket {
                Button(action: onMark) {
                    HStack(alignment: .center, spacing: 8) {
                        if let lockup = Brand.image("paradox-lockup") {
                            Image(nsImage: lockup).resizable().aspectRatio(contentMode: .fit)
                                .frame(height: 26).foregroundStyle(Brand.ink)
                        }
                        Spacer()
                        Text("© \(String(Self.year)) PARADOXICA Ltd. · ★★★★★ × PARADOX™")
                            .font(Brand.sans(10)).foregroundStyle(Brand.muted).lineLimit(1).fixedSize()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("paradoxica.co.uk")
            .markLink()
                .padding(.top, 16)
            } else {
                Button(action: onMark) {
                    HStack(alignment: .center) {
                        ParadoxMark(width: 150)
                        Spacer()
                        legal
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("paradoxica.co.uk")
            .markLink()
                .padding(.top, 16)
            }
        }
    }

    private func planCaption(_ plan: String) -> some View {
        Text(plan).font(Brand.sans(13)).foregroundStyle(Brand.muted)
    }

    private var settingsAndQuit: some View {
        // Centred spells it out: "Settings  Quit".
        PopoverControls(style: variant == .centredStack || variant == .centredColumns ? .words : Brand.controlsStyle,
                        onSettings: onSettings, onQuit: onQuit)
    }

    /// The wheel centred, then the same details as beside it in the classic
    /// layout: centred in one stack, or in two columns.
    private var centredDetails: some View {
        VStack(spacing: 0) {
            GaugeView(percent: data.percent, decimals: data.decimals, resets: data.weekOut ? data.weekResets : nil, label: data.weekOnly ? "THIS WEEK" : "USED")
            if let plan = data.planUnderWheel { planCaption(plan).padding(.top, 14) }
            if variant == .centredStack {
                VStack(spacing: 0) {
                    sessionBlock(alignment: .center)
                    // Model Usage off: no block and no gap, as if it were never there.
                    if hasWeekBlock { weekBlock(alignment: .center).padding(.top, 18) }
                }
                .padding(.top, 26)
            } else {
                HStack(alignment: .top) {
                    sessionBlock(alignment: .leading)
                    Spacer(minLength: 16)
                    if hasWeekBlock { weekBlock(alignment: .trailing) }
                }
                .padding(.top, 28)
            }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func sessionBlock(alignment: HorizontalAlignment) -> some View {
        if data.weekOut || data.weekOnly, let time = data.weekResets {
            VStack(alignment: alignment, spacing: 5) {
                Text(data.weekOut ? "Weekly limit reached" : "Week resets").font(Brand.sans(13)).foregroundStyle(Brand.muted)
                if !data.weekOut { Text(time).font(Brand.sans(22)).monospacedDigit().foregroundStyle(Brand.ink) }
                if let until = data.weekResetsIn { fact("In", until) }
                if data.weekOnly, let burnAt = data.burnAt { fact("Predicted token burn at", burnAt).padding(.top, 7) }
            }
        } else if data.noSession {
            VStack(alignment: alignment, spacing: 5) {
                Text("No session running").font(Brand.sans(13)).foregroundStyle(Brand.muted)
                Text("Starts with your next message").font(Brand.sans(13)).foregroundStyle(Brand.ink)
            }
        } else if let time = data.newSession {
            VStack(alignment: alignment, spacing: 5) {
                Text("New session").font(Brand.sans(13)).foregroundStyle(Brand.muted)
                Text(time).font(Brand.sans(22)).monospacedDigit().foregroundStyle(Brand.ink)
                if let until = data.sessionIn { fact("In", until) }
                if let burnAt = data.burnAt { fact("Predicted token burn at", burnAt).padding(.top, 7) }
            }
        }
    }

    private var hasModelUsage: Bool { data.weekly != nil || data.top != nil }
    private var hasWeekBlock: Bool { hasModelUsage || data.resets != nil || data.credits != nil || data.apiCredits != nil }

    /// Weekly and Top Model as a small grid: labels share a left edge, the
    /// percentages a right edge, whatever the block's position.
    private func weekBlock(alignment: HorizontalAlignment) -> some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 8, verticalSpacing: 7) {
            if let weekly = data.weekly, !data.weekOut { weekRow("Weekly", weekly) }
            if let top = data.top {
                if let out = data.topOutLine { textRow("Top Model", out) } else { weekRow("Top Model", top) }
            }
            if let resets = data.resets { textRow("Reset Tokens", "\(resets)").help(data.resetsDetail ?? "") }
            if let credits = data.credits { textRow("Credits", credits) }
            if let api = data.apiCredits {
                textRow("API Credits", api).onTapGesture { if data.apiSignIn { onAPISignIn() } }
            }
        }
        .font(Brand.sans(13))
    }

    private func weekRow(_ label: String, _ value: Double) -> some View {
        textRow(label, percentText(value, decimals: data.decimals))
    }

    private func textRow(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(Brand.muted)
            Text(value).monospacedDigit().foregroundStyle(Brand.ink)
                .gridColumnAlignment(.trailing)
        }
    }

    // MARK: A — centred, ruled

    private var centred: some View {
        VStack(spacing: 0) {
            GaugeView(percent: data.percent, decimals: data.decimals, resets: data.weekOut ? data.weekResets : nil, label: data.weekOnly ? "THIS WEEK" : "USED").padding(.top, 12)
            if data.newSession != nil { sessionLine.padding(.top, 26) }
            if let weeklyLine { weeklyLine.padding(.top, 7) }
            connect
            if !data.turns.isEmpty {
                rule.padding(.top, 28)
                turns(quiet: false).padding(.top, 22)
            }
            notices
            rule.padding(.top, 24)
            Button(action: onMark) {
                VStack(spacing: 10) {
                    ParadoxMark(width: 150)
                    legal
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("paradoxica.co.uk")
            .markLink()
            .padding(.top, 22)
        }
    }

    // MARK: B — gauge left, facts right

    private var split: some View {
        VStack(spacing: 0) {
            HStack(spacing: 28) {
                GaugeView(percent: data.percent, decimals: data.decimals, resets: data.weekOut ? data.weekResets : nil, label: data.weekOnly ? "THIS WEEK" : "USED")
                VStack(alignment: .leading, spacing: 8) {
                    if let time = data.newSession {
                        Text("New session").font(Brand.sans(12)).foregroundStyle(Brand.muted)
                        Text(time).font(Brand.sans(13)).monospacedDigit().foregroundStyle(Brand.ink)
                            .padding(.bottom, 6)
                    }
                    if let weeklyLine { weeklyLine }
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 12)
            connect
            if !data.turns.isEmpty {
                rule.padding(.top, 28)
                turns(quiet: false).padding(.top, 22)
            }
            rule.padding(.top, 24)
            Button(action: onMark) {
                HStack(alignment: .center) {
                    ParadoxMark(width: 150)
                    Spacer()
                    legal
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("paradoxica.co.uk")
            .markLink()
            .padding(.top, 20)
        }
    }

    // MARK: C — no rules, spacing only

    private var bare: some View {
        VStack(spacing: 0) {
            GaugeView(percent: data.percent, decimals: data.decimals, resets: data.weekOut ? data.weekResets : nil, label: data.weekOnly ? "THIS WEEK" : "USED").padding(.top, 12)
            if data.newSession != nil { sessionLine.padding(.top, 26) }
            connect
            if !data.turns.isEmpty {
                turns(quiet: true).padding(.top, 40)
            }
            Button(action: onMark) {
                ParadoxMark(width: 180).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("paradoxica.co.uk")
            .markLink()
            .padding(.top, 44)
        }
    }
}

// MARK: - Live popover

struct ParadoxPopover: View {
    @ObservedObject var monitor: UsageMonitor
    var variant: ParadoxVariant = .classicRight

    private var showModelUsage: Bool {
        variant != .centredStack && variant != .centredColumns || monitor.settings.showModelUsage
    }

    /// The last five stretches of work, newest first: this Mac's turns, and what
    /// was done in chats, cloud sessions or on the phone.
    private func turnRows(newest: String?) -> [ParadoxPopoverData.Turn] {
        var rows: [(at: Date, row: ParadoxPopoverData.Turn)] = []
        for turn in monitor.recentTurns {
            let row = ParadoxPopoverData.Turn(
                id: turn.id,
                model: prettyModelName(turn.model),
                ago: relativeTime(turn.timestamp, relativeTo: monitor.now),
                impact: turnImpactText(turn, calibrationFactor: monitor.impactFactor,
                                       isLatest: turn.id == newest, latestImpact: monitor.lastTurnPercentImpact))
            rows.append((at: turn.timestamp, row: row))
        }
        if !monitor.hasSession {
            for use in monitor.syncState.elsewhere ?? [] {
                let row = ParadoxPopoverData.Turn(
                    id: use.id, model: use.name,
                    ago: relativeTime(use.timestamp, relativeTo: monitor.now),
                    impact: String(format: "+%.2f%%", use.percent))
                rows.append((at: use.timestamp, row: row))
            }
        } else {
            for entry in monitor.syncState.sessionElsewhere?.entries ?? [] {
                let row = ParadoxPopoverData.Turn(
                    id: entry.id, model: elsewhereDefaultName,
                    ago: relativeTime(entry.lastAt, relativeTo: monitor.now),
                    impact: String(format: "+%.2f%%", entry.percent))
                rows.append((at: entry.lastAt, row: row))
            }
        }
        return rows.sorted { $0.at > $1.at }.prefix(5).map { $0.row }
    }

    private var data: ParadoxPopoverData {
        let newest = monitor.recentTurns.first?.id
        // Out of usage (100%, or Claude Code says so): no prediction. The estimate
        // would return "now", a time that changes every second; the white bar says it.
        let weekOut = monitor.weeklyExhausted
        let weekOnly = !monitor.hasSession
        let out = monitor.sessionExhausted || (monitor.hasSession && (monitor.syncState.sessionPercent ?? 0) >= 100)
            || monitor.activeLimit != nil || weekOut
        let burn = monitor.settings.showBurn && !out
            // At this session's pace, always a time: hidden when it fell after the
            // reset, which read as broken (Labern, 2026-12-08: "burn broken again").
            ? (weekOnly
                ? sessionRunOutEstimate(percent: monitor.syncState.weeklyPercent,
                                        resetsAt: monitor.syncState.weeklyResetsAt, capAtReset: false,
                                        windowLength: 7 * 86_400)
                : sessionRunOutEstimate(percent: monitor.syncState.sessionPercent,
                                        resetsAt: monitor.syncState.sessionResetsAt, capAtReset: false))
            : nil
        var weeklyShown: Double?, topShown: Double?
        if showModelUsage, let weekly = monitor.syncState.weeklyPercent {
            weeklyShown = monitor.shownPercent(weekly, precise: monitor.syncState.weeklyPrecise)
        }
        if showModelUsage, let top = monitor.syncState.topModelPercent {
            topShown = monitor.shownPercent(top, precise: monitor.syncState.topModelPrecise)
        }
        return ParadoxPopoverData(
            percent: monitor.headlinePercent,
            newSession: weekOnly ? nil : monitor.syncState.sessionResetsAt?.formatted(date: .omitted, time: .shortened),
            sessionIn: weekOnly ? nil : monitor.syncState.sessionResetsAt.map(durationUntil),
            // Model Usage can be hidden only in Centred; Standard always shows it.
            weekly: weeklyShown,
            top: topShown,
            topOut: showModelUsage ? monitor.topModelOutText : nil,
            turns: turnRows(newest: newest),
            connectTitle: monitor.isConnected
                ? (monitor.syncState.lastFetchFailed ? "Reconnect" : nil)
                : "Connect Claude account",
            limit: monitor.limitNotice,
            burnAt: burn.map(burnTimeText),
            burnIn: burn.map(durationUntil),
            resets: monitor.settings.showResets ? monitor.limitResets.flatMap { $0.total > 0 ? $0.total : nil } : nil,
            resetsDetail: monitor.limitResets.map { resetsDescription($0, topModel: monitor.syncState.topModelName) },
            credits: monitor.settings.showCredits ? monitor.credits?.summary : nil,
            apiCredits: monitor.apiCreditsText,
            apiSignIn: monitor.apiCreditsFailure == .signedOut,
            noSession: monitor.isConnected && !monitor.syncState.lastFetchFailed && !out && !weekOnly
                && (monitor.syncState.sessionResetsAt.map { $0 <= monitor.now } ?? true),
            plan: monitor.syncState.plan?.name,
            weekOnly: weekOnly,
            weekResets: monitor.weeklyResetText,
            weekResetsIn: monitor.syncState.weeklyResetsAt.map(durationUntil),
            weekOut: weekOut,
            decimals: monitor.settings.showDecimals,
            planPosition: monitor.settings.planPosition
        )
    }

    var body: some View {
        ParadoxPopoverContent(
            data: data,
            variant: variant,
            onSettings: { monitor.openSettings() },
            onQuit: { NSApplication.shared.terminate(nil) },
            onConnect: { monitor.openConnectWindow() },
            onAPISignIn: { monitor.openAPIConnectWindow() },
            onMark: { NSWorkspace.shared.open(URL(string: "https://paradoxica.co.uk")!) }
            // Feedback and Manual live in Settings, beside its title.
        )
    }
}

// MARK: - Mock-ups as images

/// Draws each proposal from the real views, at 2×, with sample figures.
/// File names are stable: a proposal keeps its picture once it's been shown.
@MainActor
func renderParadoxMockups(to folder: String) {
    let dir = URL(fileURLWithPath: folder, isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let shots: [(String, ParadoxVariant, String)] = [
        ("controls-top", .classicRight, "Canela-Regular"),
        ("controls-footer", .classicFooter, "Canela-Regular"),
        ("controls-title", .classicTitle, "Canela-Regular"),
        ("title-canela", .classicRight, "Canela-Regular"),
        ("title-deck", .classicRight, "CanelaDeck-Regular"),
        ("title-text", .classicRight, "CanelaText-Regular"),
        ("title-graphik-light", .classicRight, "Graphik-Light"),
        ("title-graphik", .classicRight, "Graphik-Regular"),
        ("title-graphik-medium", .classicRight, "Graphik-Medium"),
        ("title-graphik-semibold", .classicRight, "Graphik-Semibold"),
        ("centred", .centred, "Canela-Regular"),
        ("footer-bracket", .classicBracket, "Canela-Regular"),
        ("centred-stack", .centredStack, "Canela-Regular"),
        ("centred-columns", .centredColumns, "Canela-Regular"),
    ]
    for style in ControlsStyle.allCases where style != .original {
        Brand.controlsStyle = style
        save(ParadoxPopoverContent(data: .sample, variant: .classicRight), as: "controls-\(style.rawValue)", in: dir)
    }
    Brand.controlsStyle = .original
    save(SettingsSample(), as: "settings-redesign", in: dir)
    for style in ChoiceStyle.allCases { save(ChoiceStyleSample(style: style), as: "buttons-\(style.rawValue)", in: dir) }
    // Every menu bar look, with the pie and with the ring, as the real item draws it.
    let resets = Calendar.current.date(bySettingHour: 4, minute: 29, second: 0, of: Date())
    save(VStack(spacing: 6) {
        ForEach(MenuBarLook.allCases, id: \.self) { look in
            ForEach([false, true], id: \.self) { ring in
                HStack {
                    Text(look.label + (ring ? " · ring" : "")).font(Brand.sans(11)).foregroundStyle(Brand.muted).frame(width: 150, alignment: .leading)
                    MenuBarReplica(settings: { var x = AppSettings(); x.menuBarLook = look; x.useRing = ring; x.showLastTurn = false; return x }(),
                                   menuBarText: "28%  ›  New session at 4:29", percent: 28, resetsAt: resets)
                }
            }
        }
    }.padding(16).frame(width: 560), as: "menubar-looks", in: dir)
    for look in ToggleLook.allCases { save(ToggleLookSample(look: look), as: "toggles-\(look.rawValue)", in: dir) }
    for style in MenuBarStyle.allCases { save(MenuBarStyleSample(style: style), as: "menubar-\(style.rawValue)", in: dir) }
    // The pie in each colour, as the menu bar draws it (not saved to settings).
    let keepPie = sharedMonitor.settings.pieColour
    for colour in PieColour.allCases {
        sharedMonitor.settings.pieColour = colour
        save(HStack(spacing: 24) {
            ForEach([10.0, 35.0, 64.0, 92.0], id: \.self) { p in
                VStack(spacing: 6) {
                    Image(nsImage: renderPieIconImage(percent: p, trailingGap: 0)).resizable().frame(width: 32, height: 32)
                    Text("\(Int(p))%").font(Brand.sans(11)).foregroundStyle(Brand.muted)
                }
            }
        }.padding(24), as: "pie-\(colour.rawValue)", in: dir)
    }
    sharedMonitor.settings.pieColour = keepPie
    sharedMonitor.settings.pieColour = .modern
    WheelPalette.fullGradientInPie = true
    save(HStack(spacing: 24) {
        ForEach([10.0, 35.0, 64.0, 92.0], id: \.self) { p in
            VStack(spacing: 6) {
                Image(nsImage: renderPieIconImage(percent: p, trailingGap: 0)).resizable().frame(width: 32, height: 32)
                Text("\(Int(p))%").font(Brand.sans(11)).foregroundStyle(Brand.muted)
            }
        }
    }.padding(24), as: "pie-modern-full", in: dir)
    WheelPalette.fullGradientInPie = false
    var rows: [(String, [NSImage])] = []
    for colour in PieColour.allCases {
        sharedMonitor.settings.pieColour = colour
        rows.append((colour.label, [28.0, 64.0, 92.0].map { renderPieIconImage(percent: $0, diameter: 96, trailingGap: 0) }))
    }
    rows.append(("Ring", [28.0, 64.0, 92.0].map { renderRingImage(percent: $0, diameter: 96) }))
    sharedMonitor.settings.pieColour = keepPie
    save(VStack(alignment: .leading, spacing: 14) {
        ForEach(rows.indices, id: \.self) { i in
            HStack(spacing: 20) {
                Text(rows[i].0).font(Brand.sans(13)).foregroundStyle(Brand.muted).frame(width: 80, alignment: .leading)
                ForEach(rows[i].1.indices, id: \.self) { k in Image(nsImage: rows[i].1[k]) }
            }
        }
    }.padding(20), as: "pie-closeup", in: dir)
    sharedMonitor.settings.pieColour = keepPie
    save(ParadoxPopoverContent(data: .sample, variant: .classicRight, feedbackManualAboveFooter: true), as: "popover-feedback-manual", in: dir)
    save(ParadoxPopoverContent(data: .sample, variant: .centredStack, feedbackManualAboveFooter: true), as: "popover-feedback-manual-centred", in: dir)
    var noModel = ParadoxPopoverData.sample; noModel.weekly = nil; noModel.top = nil
    save(ParadoxPopoverContent(data: noModel, variant: .centredStack), as: "centred-no-model-usage", in: dir)
    for option in AppearanceOption.allCases {
        save(AppearanceOptionSample(option: option), as: "appearance-\(option.rawValue)", in: dir)
    }
    save(FeedbackCard(m: FeedbackModel()).padding(.top, 12).frame(width: 560, height: 380), as: "feedback", in: dir)
    save(FeedbackCard(m: FeedbackModel()).padding(.top, 12).frame(width: 520, height: 340), as: "feedback-min", in: dir)
    save(FeedbackCard(m: FeedbackModel()).padding(.top, 12).frame(width: 900, height: 620), as: "feedback-large", in: dir)
    save(ManualPage(scrolls: false).frame(width: 420), as: "manual-narrow", in: dir)
    save(ManualPage(scrolls: false).frame(width: 760), as: "manual", in: dir)
    for look in MenuBarLook.allCases {
        save(SettingsSample(preset: look), as: "settings-preset-\(look.rawValue)", in: dir)
    }
    save(SettingsSample(preset: .ringOnly) { $0.showNextSession = true }, as: "settings-preset-custom", in: dir)
    save(SettingsSample { $0.layout = .paradoxCentred }, as: "settings-centred", in: dir)
    save(SettingsSample(proposal: .add), as: "settings-add", in: dir)
    save(SettingsSample(proposal: .remove), as: "settings-remove", in: dir)
    save(ScaledToFit(scale: 1.3) { ParadoxPopoverContent(data: .sample, variant: .classicRight) }, as: "size-130", in: dir)
    save(ScaledToFit(scale: 0.85) { ParadoxPopoverContent(data: .sample, variant: .classicRight) }, as: "size-85", in: dir)
    var out = ParadoxPopoverData.sample
    out.percent = 100
    out.limit = LimitNoticeData(newSession: "23:30", refillIn: "48 min", wrapping: true)
    save(ParadoxPopoverContent(data: out, variant: .classicRight), as: "limit-notice", in: dir)
    // Self-checks for app-target code the unit tests can't reach.
    if AppSettings().activePreset != .classic { print("SELF-CHECK FAIL: default settings are not the Original preset") }
    let twoLinks = ManualPage.parse("# M\n\nIntro\n\n[a](https://x.com) · [b](https://y.com)\n").blocks
    if case .link = twoLinks.first { print("SELF-CHECK FAIL: two links on one line became one link button") }
    let oneLink = ManualPage.parse("# M\n\nIntro\n\n[a](https://x.com)\n").blocks
    if case .link = oneLink.first {} else { print("SELF-CHECK FAIL: a lone link is not a link button") }
    print("self-checks done")
    var live = ParadoxPopoverData.sample
    live.percent = 93; live.newSession = "02:20"; live.sessionIn = "23 min"; live.burnAt = "02:17"
    live.weekly = 64; live.top = 69; live.resets = nil; live.credits = nil
    save(ParadoxPopoverContent(data: live, variant: .classicRight), as: "classic-live", in: dir)
    save(ScaledToFit(scale: 1.3) { ParadoxPopoverContent(data: live, variant: .classicRight) }, as: "classic-live-130", in: dir)
    save(ScaledToFit(scale: 0.85) { ParadoxPopoverContent(data: live, variant: .classicRight) }, as: "classic-live-85", in: dir)
    live.burnAt = nil
    save(ParadoxPopoverContent(data: live, variant: .classicRight), as: "classic-live-noburn", in: dir)
    var idle = ParadoxPopoverData.sample
    idle.percent = 0; idle.newSession = nil; idle.sessionIn = nil; idle.burnAt = nil; idle.noSession = true
    idle.weekly = 7; idle.top = 8; idle.resets = nil; idle.credits = nil
    save(ParadoxPopoverContent(data: idle, variant: .classicRight), as: "no-session-classic", in: dir)
    save(ParadoxPopoverContent(data: idle, variant: .centredStack), as: "no-session-centred", in: dir)
    // Ultra: no five-hour session, the wheel is the week.
    var ultra = ParadoxPopoverData.sample
    ultra.plan = "Ultra"; ultra.weekOnly = true; ultra.percent = 34; ultra.weekly = 34
    ultra.newSession = nil; ultra.sessionIn = nil; ultra.weekResets = "Mon 11:00"; ultra.weekResetsIn = "6d 17h"
    ultra.burnAt = "Sat 18:40"; ultra.resets = nil; ultra.credits = nil
    save(ParadoxPopoverContent(data: ultra, variant: .classicRight), as: "plan-ultra", in: dir)
    save(ParadoxPopoverContent(data: ultra, variant: .centredStack), as: "plan-ultra-centred", in: dir)
    ultra.planPosition = .underWheel
    save(ParadoxPopoverContent(data: ultra, variant: .classicRight), as: "plan-ultra-under-wheel", in: dir)
    save(ParadoxPopoverContent(data: ultra, variant: .centredStack), as: "plan-ultra-centred-under-wheel", in: dir)
    ultra.planPosition = .underTitle
    // Out for the week: the wheel says when it resets, never 0%.
    var weekOut = ultra
    weekOut.weekOut = true; weekOut.percent = 100; weekOut.weekly = 100; weekOut.burnAt = nil
    weekOut.weekResetsIn = "2d 4h"
    weekOut.limit = LimitNoticeData(newSession: "Mon 11:00", refillIn: "2d 4h", wrapping: false)
    save(ParadoxPopoverContent(data: weekOut, variant: .classicRight), as: "plan-week-out", in: dir)
    var topOut = ParadoxPopoverData.sample
    topOut.plan = "Ultra"; topOut.top = 100; topOut.topOut = "Mon 11:00"
    save(ParadoxPopoverContent(data: topOut, variant: .classicRight), as: "top-model-out-classic", in: dir)
    save(ParadoxPopoverContent(data: topOut, variant: .centredStack), as: "top-model-out-centred", in: dir)
    var sessOut = ParadoxPopoverData.sample
    sessOut.plan = "Ultra"; sessOut.percent = 100; sessOut.burnAt = nil; sessOut.burnIn = nil
    sessOut.limit = LimitNoticeData(newSession: "22:19", refillIn: "4h 15m", wrapping: false)
    save(ParadoxPopoverContent(data: sessOut, variant: .classicRight), as: "session-out-classic", in: dir)
    var maxOut = weekOut
    maxOut.plan = "Max"; maxOut.weekOnly = false
    save(ParadoxPopoverContent(data: maxOut, variant: .classicRight), as: "plan-max-week-out", in: dir)
    var maxLive = live
    maxLive.plan = "Max"; maxLive.burnAt = "02:17"
    save(ParadoxPopoverContent(data: maxLive, variant: .classicRight), as: "plan-max", in: dir)
    var calm = ParadoxPopoverData.sample
    calm.burnAt = "21:40"
    save(ParadoxPopoverContent(data: calm, variant: .centredStack), as: "centred-burn-after-reset", in: dir)
    calm.burnAt = nil
    save(ParadoxPopoverContent(data: calm, variant: .centredStack), as: "centred-burn-hidden", in: dir)
    out.limit = LimitNoticeData(newSession: "23:30", refillIn: "48 min", wrapping: true, resets: 3)
    save(ParadoxPopoverContent(data: out, variant: .classicRight), as: "limit-notice-resets", in: dir)
    out.limit = LimitNoticeData(newSession: "23:30", refillIn: "48 min", wrapping: false, resets: 1)
    save(ParadoxPopoverContent(data: out, variant: .centred), as: "limit-notice-reset-centred", in: dir)
    for (name, variant, face) in shots {
        Brand.titleFace = face
        let view = ParadoxPopoverContent(data: .sample, variant: variant)
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            print("could not render \(name)")
            continue
        }
        let url = dir.appendingPathComponent("usage-\(name).png")
        try? png.write(to: url)
        print(url.path)
    }
    Brand.titleFace = "Canela-Regular"
}

@MainActor
private func save<V: View>(_ view: V, as name: String, in dir: URL) {
    let renderer = ImageRenderer(content: view.background(Brand.ground).environment(\.colorScheme, .dark))
    renderer.scale = 2
    guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
          let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
        print("could not render \(name)"); return
    }
    let url = dir.appendingPathComponent("usage-\(name).png")
    try? png.write(to: url)
    print(url.path)
}

// MARK: - Popover size

/// Draws its content at its natural size, scaled, and reports the scaled size
/// so the popover itself grows or shrinks with it. Vector all the way: text
/// and the wheel stay sharp at any scale.
struct ScaledToFit<Content: View>: View {
    let scale: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScaleLayout(scale: scale) {
            content().scaleEffect(scale, anchor: .topLeading)
        }
    }
}

private struct ScaleLayout: Layout {
    let scale: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let child = subviews.first else { return .zero }
        let natural = child.sizeThatFits(.unspecified)
        return CGSize(width: natural.width * scale, height: natural.height * scale)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: .unspecified)
    }
}

// MARK: - The mark as a link

/// Every ★★★★★ × PARADOX™ is a link: a pointing hand, and a slight dim under
/// the pointer, so it reads as clickable before it's clicked.
private struct MarkLink: ViewModifier {
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .opacity(hover ? 0.7 : 1)
            .onHover { inside in
                withAnimation(.easeOut(duration: 0.15)) { hover = inside }
                if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
            }
    }
}

extension View {
    func markLink() -> some View { modifier(MarkLink()) }
}


/// "1 full reset, until 10 Dec · 2 Fable resets, until 9 Mar" (the hover on Resets).
func resetsDescription(_ r: LimitResets, topModel: String?) -> String {
    r.groups.map { g in
        let what = g.kind == .full ? "full reset" : "\(topModel ?? "model") reset"
        let until = g.endsAt.map { ", until " + $0.formatted(.dateTime.day().month(.abbreviated)) } ?? ""
        return "\(g.count) \(what)\(g.count == 1 ? "" : "s")\(until)"
    }.joined(separator: " · ")
}

/// "21:40" today; "Wed 11:50" on another day, so a time past midnight can't read as tonight.
func burnTimeText(_ date: Date) -> String {
    let time = date.formatted(date: .omitted, time: .shortened)
    if Calendar.current.isDateInToday(date) { return time }
    return date.formatted(.dateTime.weekday(.abbreviated)) + " " + time
}
