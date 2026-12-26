#if PERSONAL_BUILD
import SwiftUI
import AppKit

// Pictures of things that are NOT built: three ways to show Credits, and the
// features proposed for the paid version. Drawn with Usage's own type, colours
// and wheel so Labern can judge them as they would look, with made-up figures.
// `Usage --render <folder>` writes them as usage-proposal-*.png. Personal build
// only: none of this is in a published program. Every word in them is a
// placeholder until he chooses the wording.

private let popoverWidth: CGFloat = 400

private func grey(_ s: String, _ size: CGFloat = 13) -> Text { Text(s).font(Brand.sans(size)).foregroundColor(Brand.muted) }
private func white(_ s: String, _ size: CGFloat = 13, medium: Bool = false) -> Text {
    Text(s).font(Brand.sans(size, medium: medium)).foregroundColor(Brand.ink)
}
private func pair(_ label: String, _ value: String) -> Text { grey(label + " ") + white(value) }
private var rule: some View { Rectangle().fill(Brand.hairline).frame(height: 1) }

/// A hairline meter: square, white on the hairline grey. No colour.
private struct Meter: View {
    var fraction: Double
    var width: CGFloat
    var height: CGFloat = 2
    var body: some View {
        ZStack(alignment: .leading) {
            Rectangle().fill(Color(white: 0.28)).frame(width: width, height: height)
            Rectangle().fill(Brand.ink).frame(width: max(0, width * fraction), height: height)
        }
    }
}

/// The chosen word white with a line under it, the others grey: Usage's own choice control.
private func choices(_ words: [String], _ chosen: Int) -> some View {
    HStack(spacing: 14) {
        ForEach(words.indices, id: \.self) { i in
            Text(words[i]).font(Brand.sans(13)).foregroundStyle(i == chosen ? Brand.ink : Brand.muted)
                .padding(.bottom, 4)
                .overlay(alignment: .bottom) { Rectangle().fill(i == chosen ? Brand.ink : Color.clear).frame(height: 1) }
        }
    }
}

private func sectionHead(_ s: String) -> some View {
    Text(s.uppercased()).font(Brand.sans(9.5)).tracking(1.4).foregroundStyle(Brand.muted)
}

private func settingRow<C: View>(_ title: String, _ detail: String? = nil, dim: Bool = false,
                                 @ViewBuilder control: () -> C) -> some View {
    HStack(alignment: .top) {
        VStack(alignment: .leading, spacing: 3) {
            white(title)
            if let detail { grey(detail, 11) }
        }
        .opacity(dim ? 0.5 : 1)
        Spacer(minLength: 12)
        control()
    }
}

/// The tag that marks a paid thing before it is clicked: a hairline box, not a filled one.
private var proTag: some View {
    Text("Pro").font(Brand.sans(10.5)).foregroundStyle(Brand.muted)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .overlay(Rectangle().stroke(Color(white: 0.4), lineWidth: 1))
}

private struct Turns: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            grey("Usage per turn", 12)
            ForEach(ParadoxPopoverData.sample.turns.prefix(3)) { turn in
                HStack {
                    white(turn.model)
                    Spacer()
                    grey(turn.ago, 12)
                    white(turn.impact ?? "").monospacedDigit().frame(width: 64, alignment: .trailing)
                }
            }
        }
        .padding(.top, 20)
    }
}

/// The ★★★★★ layout, as the real popover lays it out, with room for a proposal.
private struct Shell<Facts: View, Strip: View, Lower: View>: View {
    var percent: Double = 91
    @ViewBuilder var facts: () -> Facts
    @ViewBuilder var strip: () -> Strip
    @ViewBuilder var lower: () -> Lower

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Usage").font(Brand.title(26)).foregroundStyle(Brand.ink)
                Spacer()
                grey("Settings"); grey("Quit").padding(.leading, 14)
            }
            HStack(alignment: .center, spacing: 28) {
                GaugeView(percent: percent)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) { facts() }
            }
            .padding(.top, 36)
            strip()
            rule.padding(.top, 28)
            lower()
            rule.padding(.top, 24)
            HStack {
                ParadoxMark(width: 150)
                Spacer()
                grey("© 2026 PARADOXICA Ltd.", 10)
            }
            .padding(.top, 16)
        }
        .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 24)
        .frame(width: popoverWidth)
        .background(Brand.ground)
    }
}

@ViewBuilder private func sessionFacts() -> some View {
    grey("New session")
    white("23:29", 22).monospacedDigit().padding(.top, 5)
    pair("In", "48 min").padding(.top, 5)
    pair("Weekly", "20%").padding(.top, 20)
    pair("Top Model", "20%").padding(.top, 7)
}

private func captioned<V: View>(_ letter: String, _ title: String, @ViewBuilder _ view: () -> V) -> some View {
    VStack(alignment: .leading, spacing: 12) {
        (white(letter + "  ", 13, medium: true) + grey(title)).padding(.leading, 24)
        view().overlay(Rectangle().stroke(Brand.hairline, lineWidth: 1))
    }
}

// MARK: - Credits, three ways (£11.50 left of a £50 monthly cap)

private struct CreditsWords: View {
    var body: some View {
        Shell(facts: {
            sessionFacts()
            pair("Credits", "£11.50 left").padding(.top, 7)
        }, strip: { EmptyView() }, lower: { Turns() })
    }
}

private struct CreditsMeter: View {
    var body: some View {
        Shell(facts: {
            sessionFacts()
            pair("Credits", "£11.50").padding(.top, 7)
            Meter(fraction: 0.23, width: 96).padding(.top, 7)
        }, strip: { EmptyView() }, lower: { Turns() })
    }
}

private struct CreditsLine: View {
    var body: some View {
        Shell(facts: { sessionFacts() }, strip: {
            VStack(spacing: 0) {
                rule.padding(.top, 28)
                HStack(spacing: 14) {
                    grey("Credits")
                    Meter(fraction: 0.23, width: 150)
                    Spacer(minLength: 0)
                    (white("£11.50") + grey(" of £50")).monospacedDigit()
                }
                .padding(.top, 16).padding(.bottom, -12)
            }
        }, lower: { Turns() })
    }
}

// MARK: - Paid version, proposals

/// 1. Run-out warning: the notification, and where it is set.
private struct WarningMock: View {
    private func banner(_ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("U").font(Brand.title(20)).foregroundStyle(Brand.ink)
                .frame(width: 34, height: 34).overlay(Rectangle().stroke(Color(white: 0.4), lineWidth: 1))
            VStack(alignment: .leading, spacing: 3) {
                grey("Usage", 11)
                white(title, 13, medium: true)
                grey(body, 12)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .overlay(Rectangle().stroke(Brand.hairline, lineWidth: 1))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            banner("80% of this session used", "At this pace you run out at 21:40. New session at 23:29.")
            banner("Weekly limit at 90%", "Resets Monday 11:00.").padding(.top, 10)
            sectionHead("Alerts").padding(.top, 26)
            settingRow("Warn me at", "A notification before the session runs out") {
                choices(["70%", "80%", "90%"], 1)
            }.padding(.top, 16)
            settingRow("Weekly limit", "The same, for the week") { choices(["On", "Off"], 0) }.padding(.top, 16)
            settingRow("When it resets", "Tell me the moment a new session starts") { choices(["On", "Off"], 0) }.padding(.top, 16)
        }
        .padding(24).frame(width: popoverWidth).background(Brand.ground)
    }
}

/// 2 and 3. Live sessions, with "Time to /compact".
private struct SessionsMock: View {
    private func session(_ name: String, _ state: String, _ stateWhite: Bool, _ facts: String, _ prompt: String,
                         context: Double, contextText: String, compact: Bool, actions: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                white(name, 13, medium: true)
                Spacer()
                Text(state).font(Brand.sans(12)).foregroundStyle(stateWhite ? Brand.ink : Brand.muted)
            }
            grey(facts, 12)
            grey("“" + prompt + "”", 12).lineLimit(1)
            HStack(spacing: 10) {
                Meter(fraction: context, width: 120)
                grey(contextText, 11).monospacedDigit()
                Spacer(minLength: 0)
                if compact { white("Time to /compact", 12) }
            }
            .padding(.top, 3)
            if actions {
                HStack(spacing: 16) { grey("Copy resume command", 12); grey("Archive", 12) }.padding(.top, 5)
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("Sessions").font(Brand.title(26)).foregroundStyle(Brand.ink)
                Spacer()
                grey("3 open", 12)
            }
            rule.padding(.top, 20)
            session("paradoxica-hub", "Needs you", true, "Fable 5.2 · 412k tokens · about $4.10",
                    "Ship the usage page and check the mirror", context: 0.91, contextText: "182k of 200k", compact: true,
                    actions: true).padding(.top, 18)
            rule.padding(.top, 18)
            session("usage-release", "Working", false, "Fable 5.2 · 96k tokens · about $1.20",
                    "Put the server behind the personal build", context: 0.34, contextText: "68k of 200k", compact: false)
                .padding(.top, 18)
            rule.padding(.top, 18)
            session("cat-games", "Idle 14 min", false, "Sonnet 5.5 · 1.2m tokens · about $6.80",
                    "Run the replay test on stage three", context: 0.62, contextText: "124k of 200k", compact: false)
                .padding(.top, 18)
        }
        .padding(24).frame(width: popoverWidth).background(Brand.ground)
    }
}

/// 4. Working / needs you, in the menu bar.
private struct MenuBarStatesMock: View {
    private func strip(_ caption: String, filled: Bool?, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            grey(caption, 11)
            HStack(spacing: 8) {
                if let filled {
                    Circle().fill(filled ? Brand.ink : Color.clear)
                        .overlay(Circle().stroke(Brand.ink, lineWidth: 1.2))
                        .frame(width: 7, height: 7)
                }
                Text(text).font(Brand.sans(13)).foregroundStyle(Brand.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(height: 26)
            .background(Color(white: 0.09))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            strip("As now", filled: nil, "91%  ›  New session at 23:29")
            strip("Claude is working", filled: false, "91%  ›  Working")
            strip("Claude is waiting for you", filled: true, "91%  ›  Needs you")
            strip("Two sessions waiting", filled: true, "91%  ›  2 need you")
            strip("Past the level you chose", filled: nil, "91%  ›  Runs out 21:40")
        }
        .padding(24).frame(width: popoverWidth).background(Brand.ground)
    }
}

/// 5. More tools and accounts.
private struct ToolsMock: View {
    private func tool(_ name: String, _ account: String?, _ percent: Int, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                (white(name) + grey(account.map { "  " + $0 } ?? "", 12))
                Spacer()
                white("\(percent)%").monospacedDigit()
            }
            Meter(fraction: Double(percent) / 100, width: popoverWidth - 48)
            grey(detail, 12)
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Usage").font(Brand.title(26)).foregroundStyle(Brand.ink)
                Spacer()
                grey("Settings"); grey("Quit").padding(.leading, 14)
            }
            choices(["All", "Claude", "Codex", "Cursor", "Gemini"], 0).padding(.top, 22)
            rule.padding(.top, 14)
            tool("Claude", "work", 91, "New session at 23:29 · Weekly 20%").padding(.top, 18)
            tool("Claude", "personal", 12, "New session at 01:10 · Weekly 4%").padding(.top, 18)
            tool("Codex", nil, 34, "Resets at 22:15").padding(.top, 18)
            tool("Cursor", nil, 58, "Resets 1 January").padding(.top, 18)
            tool("Gemini", nil, 7, "Resets at midnight").padding(.top, 18)
        }
        .padding(24).frame(width: popoverWidth).background(Brand.ground)
    }
}

/// 6. The week, as a graph a finger can run along.
private struct HistoryMock: View {
    private let days: [(String, Double)] = [("M", 0.38), ("T", 0.62), ("W", 0.91), ("T", 0.44), ("F", 0.73), ("S", 0.12), ("S", 0.27)]
    private let chosen = 2
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("This week").font(Brand.title(26)).foregroundStyle(Brand.ink)
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    pair("Wednesday", "91%")
                    grey("3 sessions · 212 turns", 12)
                }
            }
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(days.indices, id: \.self) { i in
                    VStack(spacing: 8) {
                        Rectangle().fill(i == chosen ? Brand.ink : Color(white: 0.28))
                            .frame(width: 26, height: 150 * days[i].1)
                        Text(days[i].0).font(Brand.sans(11)).foregroundStyle(i == chosen ? Brand.ink : Brand.muted)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 176, alignment: .bottom)
            .padding(.top, 26)
            rule.padding(.top, 16)
            HStack { pair("Busiest hour", "21:00"); Spacer(); pair("Most used", "Fable 5.2") }.padding(.top, 14)
        }
        .padding(24).frame(width: popoverWidth).background(Brand.ground)
    }
}

/// 7. Usage on a phone, paired, in place of the open port.
private struct PhoneMock: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("On your phone").font(Brand.title(26)).foregroundStyle(Brand.ink)
            HStack(alignment: .top, spacing: 18) {
                if let qr = generateQRCode(from: "https://paradoxica.co.uk/usage/") {
                    Image(nsImage: qr).interpolation(.none).resizable().frame(width: 104, height: 104).background(Color.white)
                }
                VStack(alignment: .leading, spacing: 8) {
                    white("Scan once to pair")
                    grey("Only a phone you have paired can read your usage. Nothing else on the network can.", 12)
                        .fixedSize(horizontal: false, vertical: true)
                    settingRow("Paired", nil) { white("iPhone") }.padding(.top, 6)
                }
            }
            .padding(.top, 22)
        }
        .padding(24).frame(width: popoverWidth).background(Brand.ground)
    }
}

/// 8. How the paid things look to someone who has not paid: tagged, greyed, the price right there.
private struct UnlockMock: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                sectionHead("Pro")
                Spacer()
                white("£9.99") + grey("  once")
            }
            settingRow("Run-out warning", "A notification before you run out", dim: true) { proTag }.padding(.top, 16)
            settingRow("Sessions", "Every Claude Code session on this Mac", dim: true) { proTag }.padding(.top, 16)
            settingRow("Time to /compact", "When a session's context is nearly full", dim: true) { proTag }.padding(.top, 16)
            settingRow("Working and needs you", "In the menu bar", dim: true) { proTag }.padding(.top, 16)
            HStack {
                Text("Unlock everything").font(Brand.sans(13, medium: true)).foregroundStyle(Brand.ground)
                    .padding(.horizontal, 16).padding(.vertical, 9).background(Brand.ink)
                Spacer()
                grey("Restore purchase", 12)
            }
            .padding(.top, 24)
            grey("One payment. No subscription.", 12).padding(.top, 12)
        }
        .padding(24).frame(width: popoverWidth).background(Brand.ground)
    }
}

// MARK: - Sheets

@MainActor
func renderProposals(to dir: URL) {
    func save<V: View>(_ view: V, as name: String) {
        let renderer = ImageRenderer(content: view.padding(28).background(Brand.ground).environment(\.colorScheme, .dark))
        renderer.scale = 2
        guard let image = renderer.nsImage, let tiff = image.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
            print("could not render \(name)"); return
        }
        let url = dir.appendingPathComponent("usage-proposal-\(name).png")
        try? png.write(to: url)
        print(url.path)
    }
    save(HStack(alignment: .top, spacing: 28) {
        captioned("A", "In words") { CreditsWords() }
        captioned("B", "With a line under it") { CreditsMeter() }
        captioned("C", "A line of its own") { CreditsLine() }
    }, as: "credits")
    save(HStack(alignment: .top, spacing: 28) {
        captioned("1", "Run-out warning") { WarningMock() }
        captioned("2", "Sessions, with Time to /compact") { SessionsMock() }
        captioned("3", "Working and needs you") { MenuBarStatesMock() }
    }, as: "pro-1")
    save(HStack(alignment: .top, spacing: 28) {
        captioned("4", "More tools and accounts") { ToolsMock() }
        captioned("5", "The week") { HistoryMock() }
        VStack(alignment: .leading, spacing: 28) {
            captioned("6", "On your phone, paired") { PhoneMock() }
            captioned("7", "Before someone has paid") { UnlockMock() }
        }
    }, as: "pro-2")
}
#endif
