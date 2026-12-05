import SwiftUI
import AppKit

// MARK: - Feedback and Manual, ported from Focus
//
// The same pieces as Focus (focus/desktop.swift: Site, SiteButton, SiteEditor,
// FootButton, FeedbackCard, ManualPage, Contents), with "Focus" replaced by
// "Usage". Feedback is posted to paradoxica.co.uk/api/feedback, which emails
// help@paradoxica.co.uk; if the site doesn't answer, the same message opens in
// a new email so nothing written is lost.

/// Focus's tokens, dark look (Usage is always black).
enum Site {
    static func hex(_ h: UInt32) -> Color {
        Color(red: Double((h >> 16) & 255) / 255, green: Double((h >> 8) & 255) / 255, blue: Double(h & 255) / 255)
    }
    static let light = false
    static var ink: Color { .white }
    static var paper: Color { .black }
    static var bg: Color { paper }
    static var surface: Color { hex(0x1A1A1A) }
    static var surface2: Color { hex(0x232323) }
    static var line: Color { hex(0x2A2A2A) }
    static var head: Color { ink }
    static var low: Color { hex(0xD0D1D2) }
    static var muted: Color { hex(0x8E8E8E) }
    enum Weight { case regular, medium, semibold }
    static let standard: CGFloat = 0.99
    static func font(_ base: CGFloat, _ w: Weight = .regular) -> Font {
        let size = (base * standard).rounded()
        let name = ["Graphik-Regular", "Graphik-Medium", "Graphik-Semibold"][w == .regular ? 0 : w == .medium ? 1 : 2]
        if NSFont(name: name, size: size) != nil { return .custom(name, size: size) }
        let fallback = ["HelveticaNeue", "HelveticaNeue-Medium", "HelveticaNeue-Bold"][w == .regular ? 0 : w == .medium ? 1 : 2]
        return .custom(fallback, size: size)
    }
}

private struct LinkCursor: ViewModifier {
    func body(content: Content) -> some View {
        content.onHover { inside in if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
    }
}
extension View { func linkCursor() -> some View { modifier(LinkCursor()) } }

struct SiteButton: View {
    let title: String, tint: Color, action: () -> Void
    init(_ title: String, tint: Color = Site.head, action: @escaping () -> Void) { self.title = title; self.tint = tint; self.action = action }
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(title).font(Site.font(16, .medium)).foregroundColor(tint).lineLimit(1).fixedSize()
                .padding(.horizontal, 14).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hover ? Site.surface : Color.clear))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Site.line, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

struct SiteEditor: NSViewRepresentable {
    @Binding var text: String
    let size: CGFloat
    static func nsFont(_ base: CGFloat) -> NSFont {
        let s = (base * Site.standard).rounded()
        return NSFont(name: "Graphik-Regular", size: s) ?? NSFont(name: "HelveticaNeue", size: s) ?? .systemFont(ofSize: s)
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView(), tv = scroll.documentView as! NSTextView
        scroll.drawsBackground = false; scroll.hasVerticalScroller = false; scroll.scrollerStyle = .overlay
        tv.drawsBackground = false; tv.isRichText = false; tv.allowsUndo = true
        let ink: NSColor = .white
        tv.font = Self.nsFont(size); tv.textColor = ink; tv.insertionPointColor = ink
        tv.typingAttributes = [.font: Self.nsFont(size), .foregroundColor: ink]
        tv.textContainerInset = NSSize(width: 0, height: 0); tv.delegate = context.coordinator; tv.string = text
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NSTextView else { return }
        if tv.string != text { tv.string = text }
        tv.font = Self.nsFont(size)
    }
    final class Coordinator: NSObject, NSTextViewDelegate {
        let parent: SiteEditor
        init(_ p: SiteEditor) { parent = p }
        func textDidChange(_ n: Notification) { if let tv = n.object as? NSTextView { parent.text = tv.string } }
    }
}

/// A small labelled button for the foot (Feedback, Manual).
struct FootButton: View {
    let symbol: String, title: String, enabled: Bool, action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) { Image(systemName: symbol).font(.system(size: 13)); Text(title).font(Site.font(15, .medium)).lineLimit(1).minimumScaleFactor(0.8) }
                .foregroundColor(enabled ? Site.head : Site.muted)
                .frame(maxWidth: .infinity).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(hover && enabled ? Site.surface2 : Site.surface))
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

/// Feedback and Manual: two quiet links, a small icon and a word each, grey,
/// white under the pointer. Same actions as Focus's foot buttons.
struct FeedbackManualRow: View {
    var size: CGFloat = 12
    var body: some View {
        HStack(spacing: 20) {
            QuietLink(symbol: "bubble.left", title: "Feedback", size: size) { FeedbackManualWindows.shared.openFeedback() }
                .help("Report a bug, suggest an idea, or say what's working well")
            QuietLink(symbol: "book", title: "Manual", size: size) { FeedbackManualWindows.shared.openManual() }
                .help("How Usage works")
            Spacer(minLength: 0)
        }
    }
}

struct QuietLink: View {
    let symbol: String, title: String
    var size: CGFloat = 12
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: size - 1, weight: .regular))
                Text(title).font(Brand.sans(size))
            }
            .foregroundStyle(hover ? Brand.ink : Brand.muted)
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.18)) { hover = h } }
    }
}

// MARK: - Feedback

final class FeedbackModel: ObservableObject {
    enum FeedbackState: Equatable { case writing, sending, sent, emailed }
    @Published var feedbackText = ""
    @Published var feedbackState = FeedbackState.writing
    var close: () -> Void = {}

    static let feedbackEndpoint = URL(string: "https://paradoxica.co.uk/api/feedback")!
    static let feedbackAddress = "help@paradoxica.co.uk"
    static let appName = "Usage"
    /// The subject every PARADOX app uses: the app's name in capitals, a space, then the rest.
    static func feedbackSubject(_ text: String) -> String {
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        let short = first.count > 60 ? String(first.prefix(57)) + "…" : first
        return appName.uppercased() + " " + (short.isEmpty ? "feedback" : short)
    }
    /// The account's email, when there is one ("accountEmail"). Never asked for.
    static var accountEmail: String { UserDefaults.standard.string(forKey: "accountEmail") ?? "" }
    var feedbackReady: Bool { !feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    func sendFeedback() {
        let text = feedbackText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard feedbackReady, feedbackState == .writing else { return }
        let email = Self.accountEmail, subject = Self.feedbackSubject(text)
        feedbackState = .sending
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        var req = URLRequest(url: Self.feedbackEndpoint, timeoutInterval: 12); req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["app": Self.appName, "to": Self.feedbackAddress, "subject": subject,
                                                                    "email": email, "version": version, "macOS": os, "message": text])
        URLSession.shared.dataTask(with: req) { [weak self] _, resp, _ in
            let ok = (resp as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
            DispatchQueue.main.async {
                guard let self else { return }
                if ok { self.feedbackState = .sent; self.feedbackText = ""; return }
                // No answer from the site: put the same message in an email, so nothing written is lost.
                var c = URLComponents(); c.scheme = "mailto"; c.path = Self.feedbackAddress
                c.queryItems = [URLQueryItem(name: "subject", value: subject),
                                URLQueryItem(name: "body", value: text + "\n\n" + (email.isEmpty ? "" : "From \(email) · ") + "\(Self.appName) \(version) · \(os)")]
                if let u = c.url { NSWorkspace.shared.open(u) }
                self.feedbackState = .emailed
            }
        }.resume()
    }
}

/// Send feedback: written in the app and sent from it.
struct FeedbackCard: View {
    @ObservedObject var m: FeedbackModel
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Send feedback").font(Site.font(28, .medium)).tracking(-0.4).foregroundColor(Site.head)
                Spacer()
                Button { m.close() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .medium)).foregroundColor(Site.low).frame(width: 28, height: 28).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
            switch m.feedbackState {
            case .sent:
                Text("Sent. Thank you.").font(Site.font(19)).foregroundColor(Site.low).padding(.vertical, 18)
                HStack { Spacer(); SiteButton("Close") { m.close() } }
            case .emailed:
                Text("Usage couldn't send it directly, so your message is in a new email to \(FeedbackModel.feedbackAddress). Send that and it will reach us.")
                    .font(Site.font(19)).foregroundColor(Site.low).fixedSize(horizontal: false, vertical: true).padding(.vertical, 12)
                HStack { Spacer(); SiteButton("Close") { m.close() } }
            default:
                Text("Report a bug, suggest an idea, or share what's working well.").font(Site.font(19)).foregroundColor(Site.low)
                ZStack(alignment: .topLeading) {
                    SiteEditor(text: $m.feedbackText, size: 19).padding(8)
                    if m.feedbackText.isEmpty {
                        Text("“The wheel stayed at 0% after I signed in.”").font(Site.font(19)).foregroundColor(Site.muted).padding(.horizontal, 13).padding(.vertical, 8).allowsHitTesting(false)
                    }
                }
                .frame(minHeight: 130, maxHeight: .infinity)              // grows with the window
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Site.bg))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Site.line, lineWidth: 1))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Site.hex(0x4A4A4A), lineWidth: 1))
                HStack(spacing: 10) {
                    Spacer()
                    SiteButton("Cancel") { m.close() }
                    Button { m.sendFeedback() } label: {
                        Text(m.feedbackState == .sending ? "Sending…" : "Send").font(Site.font(18, .medium)).foregroundColor(Site.paper)
                            .padding(.horizontal, 22).frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Site.ink))
                    }.buttonStyle(.plain)
                    .opacity(!m.feedbackReady || m.feedbackState == .sending ? 0.35 : 1).disabled(!m.feedbackReady)
                }
            }
        }
        .padding(24)
        .frame(minWidth: 520, maxWidth: .infinity, minHeight: 330, maxHeight: .infinity, alignment: .top)
        .background(Site.bg)
    }
}

// MARK: - Manual

struct HeadingRule: View {
    var body: some View { Rectangle().fill(Site.ink.opacity(0.85)).frame(height: 0.75).frame(maxWidth: .infinity) }
}

struct PanelRule: View {
    var body: some View { Rectangle().fill(Site.ink).frame(height: 1).frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 12) }
}

struct ManualPage: View {
    enum Block { case heading(String), text(String), bullets([String]), link(String, URL) }
    /// The Manual is MANUAL.md (Labern writes it; build_app.sh copies it into the
    /// app). Read once; renders fall back to the file in the project folder.
    static let document: (title: String, intro: String, blocks: [Block]) = {
        let url = Bundle.main.url(forResource: "MANUAL", withExtension: "md") ?? URL(fileURLWithPath: "MANUAL.md")
        return parse((try? String(contentsOf: url, encoding: .utf8)) ?? "# Manual\n")
    }()
    static var blocks: [Block] { document.blocks }

    /// A small Markdown reader for the Manual: # title, the first paragraph as
    /// the introduction, ## sections, paragraphs, "- " lists, and a link alone
    /// on its line as a link button. <!-- comments --> are skipped.
    static func parse(_ md: String) -> (title: String, intro: String, blocks: [Block]) {
        var text = md
        while let open = text.range(of: "<!--"), let close = text.range(of: "-->", range: open.upperBound..<text.endIndex) {
            text.removeSubrange(open.lowerBound..<close.upperBound)
        }
        var title = "Manual", intro = "", blocks: [Block] = []
        var para: [String] = [], bullets: [String] = []
        func flush() {
            if !bullets.isEmpty { blocks.append(.bullets(bullets)); bullets = [] }
            guard !para.isEmpty else { return }
            let t = para.joined(separator: " "); para = []
            if blocks.isEmpty && intro.isEmpty { intro = t; return }
            if let m = t.wholeMatch(of: #/\[([^\]]+)\]\((https?://[^)\s]+)\)/#), let url = URL(string: String(m.2)) {
                blocks.append(.link(String(m.1), url))
            } else {
                blocks.append(.text(t))
            }
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush() }
            else if line.hasPrefix("## ") { flush(); blocks.append(.heading(String(line.dropFirst(3)))) }
            else if line.hasPrefix("# ") { flush(); title = String(line.dropFirst(2)) }
            else if line.hasPrefix("- ") || line.hasPrefix("* ") { if !para.isEmpty { flush() }; bullets.append(String(line.dropFirst(2))) }
            else { if !bullets.isEmpty { flush() }; para.append(line) }
        }
        flush()
        return (title, intro, blocks)
    }
    static var sections: [String] { blocks.compactMap { if case .heading(let t) = $0 { return t } else { return nil } } }
    static let up: CGFloat = 1.1
    static func f(_ base: CGFloat, _ w: Site.Weight = .regular) -> Font { Site.font(base * up, w) }
    static let top = "§manual-top"

    /// False only for the mock-up renderer, which can't draw a scroll view.
    var scrolls = true

    var body: some View {
        ScrollViewReader { proxy in
            if scrolls {
                ScrollView(showsIndicators: false) { page(proxy) }
            } else {
                page(proxy)
            }
        }
        .background(Site.bg)
    }

    private func page(_ proxy: ScrollViewProxy) -> some View {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Self.document.title).font(Site.font(26, .medium)).tracking(-0.5).foregroundColor(Site.head).id(Self.top)
                    PanelRule()
                    Text(LocalizedStringKey(Self.document.intro))
                        .font(Self.f(17)).foregroundColor(Site.low).lineSpacing(4).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 680, alignment: .leading)
                    Contents(titles: Self.sections) { t in withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(t, anchor: .top) } }
                    ForEach(Array(Self.blocks.enumerated()), id: \.offset) { _, b in block(b, proxy) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28).padding(.top, 28).padding(.bottom, 30)
                .textSelection(.enabled)
    }

    @ViewBuilder func block(_ b: Block, _ proxy: ScrollViewProxy) -> some View {
        switch b {
        case .heading(let t):
            HStack(alignment: .firstTextBaseline) {
                Text(t).font(Self.f(22, .medium)).tracking(-0.3).foregroundColor(Site.head)
                Spacer()
                Button { withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(Self.top, anchor: .top) } } label: {
                    Text("Contents ↑").font(Self.f(13)).foregroundColor(Site.muted)
                }.buttonStyle(.plain).help("Back to the contents").linkCursor()
            }.frame(maxWidth: 680).padding(.top, 34).padding(.bottom, 2).id(t)
            HeadingRule().frame(maxWidth: 680).padding(.top, 6).padding(.bottom, 4)
        case .text(let t):
            // Markdown, so the ★★★★★ × PARADOX™ mark is a link to the site.
            Text(LocalizedStringKey(t)).font(Self.f(17)).foregroundColor(Site.low).tint(Site.head).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 680, alignment: .leading).padding(.top, 10)
        case .bullets(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(items, id: \.self) { i in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("—").font(Self.f(17)).foregroundColor(Site.muted)
                        Text(LocalizedStringKey(i)).font(Self.f(17)).foregroundColor(Site.head).tint(Site.head).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.padding(.top, 10).padding(.leading, 4)
        case .link(let t, let url):
            Button { NSWorkspace.shared.open(url) } label: {
                HStack(spacing: 6) { Text(t).font(Self.f(17, .medium)); Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold)) }
                    .foregroundColor(Site.head).underline()
            }.buttonStyle(.plain).padding(.top, 10).help(url.absoluteString).linkCursor()
        }
    }
}

/// The Manual's contents: every section, numbered down each column; click one to go to it.
struct Contents: View {
    let titles: [String], go: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Contents").font(ManualPage.f(14, .medium)).foregroundColor(Site.muted).padding(.bottom, 8)
            let half = (titles.count + 1) / 2
            HStack(alignment: .top, spacing: 16) {
                ForEach([0, 1], id: \.self) { col in
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(titles.enumerated()).filter { col == 0 ? $0.offset < half : $0.offset >= half }, id: \.offset) { i, t in
                            ContentsLine(number: i + 1, title: t) { go(t) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(16).frame(maxWidth: 680, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Site.line, lineWidth: 1))
        .padding(.top, 18)
    }
}

struct ContentsLine: View {
    let number: Int, title: String, action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("\(number)").font(ManualPage.f(15)).foregroundColor(Site.muted).frame(width: 18, alignment: .trailing).monospacedDigit()
                Text(title).font(ManualPage.f(16, .medium)).foregroundColor(hover ? Site.head : Site.low).underline(hover)
            }.padding(.vertical, 4).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 }.linkCursor()
    }
}

// MARK: - Their windows

/// Feedback and the Manual each open in a black window with no title bar.
final class FeedbackManualWindows {
    static let shared = FeedbackManualWindows()
    private var feedbackWindow: NSWindow?
    private var manualWindow: NSWindow?

    private func bare(_ content: NSView, size: NSSize) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                         styleMask: [.titled, .closable, .fullSizeContentView, .resizable], backing: .buffered, defer: false)
        // The window decides its size, not the SwiftUI content: otherwise the
        // hosting view fights every drag and the page jumps or strands itself.
        if let host = content as? NSHostingView<AnyView> { host.sizingOptions = [] }
        content.autoresizingMask = [.width, .height]
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        w.isMovableByWindowBackground = true
        w.backgroundColor = .black
        w.appearance = NSAppearance(named: .darkAqua)
        w.isReleasedWhenClosed = false
        w.contentView = content
        w.center()
        return w
    }

    /// To the left of Settings, top edges level, when there's room; otherwise
    /// centred on the screen. Never under the popover or Settings: same raised
    /// (floating) layer as them, so it always opens in front.
    private func place(_ w: NSWindow, beside anchor: NSWindow?) {
        let settings = anchor ?? NSApp.windows.first { $0.isVisible && $0.title == "Usage Settings" }
        w.level = .floating
        guard let settings, let screen = (settings.screen ?? NSScreen.main)?.visibleFrame else { w.center(); return }
        let gap: CGFloat = 16
        let x = settings.frame.minX - gap - w.frame.width
        if x >= screen.minX {
            let top = min(settings.frame.maxY, screen.maxY)
            w.setFrameTopLeftPoint(NSPoint(x: x, y: max(top, screen.minY + w.frame.height)))
        } else {
            w.setFrameOrigin(NSPoint(x: screen.midX - w.frame.width / 2, y: screen.midY - w.frame.height / 2))
        }
    }

    func openFeedback() {
        let anchor = NSApp.keyWindow
        let model = FeedbackModel()
        // Resizable like any window: the card fills it, the writing box grows.
        let card = NSHostingView(rootView: AnyView(FeedbackCard(m: model).padding(.top, 12)))
        let w = bare(card, size: NSSize(width: 560, height: 380))
        w.contentMinSize = NSSize(width: 520, height: 340)
        place(w, beside: anchor)
        w.standardWindowButton(.closeButton)?.isHidden = true      // the card has its own ×
        model.close = { [weak w] in w?.close() }
        feedbackWindow = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openManual() {
        let anchor = NSApp.keyWindow
        if let w = manualWindow { place(w, beside: anchor); w.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        // The page fills the window at any size; the text column keeps its 680 pt
        // measure and stays on the left edge, like Focus.
        let page = AnyView(ManualPage().frame(minWidth: 420, maxWidth: .infinity, minHeight: 320, maxHeight: .infinity, alignment: .topLeading))
        let w = bare(NSHostingView(rootView: page), size: NSSize(width: 760, height: 720))
        w.contentMinSize = NSSize(width: 420, height: 320)
        place(w, beside: anchor)
        manualWindow = w
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Feedback and Manual as two large buttons, half the width each: a hairline
/// box, a small icon and the word, grey at rest, white under the pointer.
struct FeedbackManualButtons: View {
    var body: some View {
        HStack(spacing: 10) {
            WideButton(symbol: "bubble.left", title: "Feedback") { FeedbackManualWindows.shared.openFeedback() }
                .help("Report a bug, suggest an idea, or say what's working well")
            WideButton(symbol: "book", title: "Manual") { FeedbackManualWindows.shared.openManual() }
                .help("How Usage works")
        }
    }
}

struct WideButton: View {
    let symbol: String, title: String, action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 14))
                Text(title).font(Brand.sans(15))
            }
            .foregroundStyle(hover ? Brand.ink : Brand.muted)
            .frame(maxWidth: .infinity).frame(height: 44)
            .overlay(Rectangle().strokeBorder(hover ? Brand.ink.opacity(0.6) : Brand.hairlineInk, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.18)) { hover = h } }
    }
}
