import SwiftUI
import Combine
import AppKit
import Foundation
import ServiceManagement
import UsageCore

// MARK: - Persisted settings

enum SeparatorStyle: String, Codable, CaseIterable {
    case chevron, dot, bar, diamond

    var glyph: String {
        switch self {
        case .chevron: return "›"
        case .dot: return "∙"
        case .bar: return "│"
        case .diamond: return "⋄"
        }
    }

    var label: String {
        switch self {
        case .chevron: return "Chevron"
        case .dot: return "Dot"
        case .bar: return "Bar"
        case .diamond: return "Diamond"
        }
    }
}

// MARK: - Appearance

/// The app's look. Every window draws its backdrop through `AppBackground`,
/// which resolves the current theme in one place — so a theme is a few lines
/// here, not an edit to every view.
enum AppTheme: String, Codable, CaseIterable {
    /// ★★★★★ × PARADOX: pure black, as on paradoxica.co.uk. The default.
    case paradox
    /// The original purple gradient.
    case legacy

    var label: String {
        switch self {
        case .paradox: return "Black"
        case .legacy: return "Legacy"
        }
    }
}

/// How much the popover shows. Independent of the theme: either layout
/// works in either appearance.
enum MenuIcon: CaseIterable, Hashable {
    case pie, ring, off
    var label: String { self == .pie ? "Pie" : self == .ring ? "Ring" : "Off" }
}

/// The menu bar pie's colours. Legacy: the original teal, amber and red by
/// level. Modern: the wheel's own gradient.
enum PieColour: String, Codable, CaseIterable {
    /// legacy: teal / amber / red by level. modern: one solid colour, the
    /// wheel's tip ("where you are"). gradient: the smooth teal → violet → pink
    /// across the filled part ("how much you've done").
    case legacy, modern, gradient
    var label: String { self == .legacy ? "Legacy" : self == .modern ? "Solid" : "Gradient" }
}

enum AppLayout: String, Codable, CaseIterable {
    /// Everything.
    case full
    /// Only the gauge, the recent turns and the footer.
    case minimalist
    /// ★★★★★ × PARADOX: the wheel left, facts right, turns beneath.
    case paradox
    /// ★★★★★ × PARADOX with the wheel centred and the mark at the foot.
    case paradoxCentred

    var label: String {
        switch self {
        case .full: return "Full"
        case .minimalist: return "Minimalist"
        case .paradox: return "★★★★★"
        case .paradoxCentred: return "Centred"
        }
    }
}

/// The backdrop of every Usage window and the popover.
struct AppBackground: View {
    @ObservedObject private var monitor = sharedMonitor

    var body: some View {
        switch monitor.settings.theme {
        case .paradox:
            Color.black
        case .legacy:
            LinearGradient(colors: [.bgDeep, .bgMid, .bgDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

/// Where the popover names the plan ("Ultra", "Max"): under the word
/// Usage, under the wheel, or nowhere. Settings › Appearance › Plan.
enum PlanPosition: String, Codable, CaseIterable {
    case underTitle, underWheel, off
    var label: String {
        switch self {
        case .underTitle: return "Under Usage"
        case .underWheel: return "Under circle"
        case .off: return "Off"
        }
    }
}

struct AppSettings: Codable {
    var theme: AppTheme = .paradox
    var planPosition: PlanPosition = .underTitle
    var layout: AppLayout = .full
    /// Size of the whole popover, 1 = as designed (0.85…1.3).
    var textScale: Double = 1.0
    /// Minimalist layouts: show Weekly and Top Model beside or under the wheel.
    var showModelUsage: Bool = true
    /// Minimalist layouts: show when the session is predicted to run out.
    var showBurn: Bool = true
    /// Minimalist layouts: show "Reset Tokens N" (claude.ai: "Limit resets") in the popover.
    /// The out-of-usage bar still says when resets are available.
    var showResets: Bool = true
    /// "API Credits" (the Console's balance, X/Y) on the main screen, below Credits. Never in the menu bar.
    var showAPICredits: Bool = false
    /// Developer mode: "Credits" (usage credits remaining, X/Y) in the popover. On by default.
    var showCredits: Bool = false   // off by default (2026-12-03: the Credits line is a stopgap; to be redesigned)
    var pieColour: PieColour = .modern
    /// How the menu bar item is drawn (temporary picker in Settings while choosing).
    var menuBarLook: MenuBarLook = .classic

    /// A preset is a complete menu bar: the look plus a value for every option
    /// under it, so choosing one visibly sets each control. Changing any option
    /// afterwards makes it Custom (see `activePreset`). Labern, 2026-12-03: "If
    /// you try the presets, all of the things below it need to modify it."
    mutating func apply(preset look: MenuBarLook) {
        let p = look.preset
        menuBarLook = look
        menuIcon = p.icon
        if p.icon == .pie { pieColour = p.pieColour }
        showPercent = p.percent
        showNextSession = p.nextSession
        showLastTurn = p.lastTurn
        separatorStyle = p.separator
    }

    /// The preset these settings match exactly, or nil when they've been changed by hand (Custom).
    var activePreset: MenuBarLook? {
        let p = menuBarLook.preset
        let same = menuIcon == p.icon && (p.icon != .pie || pieColour == p.pieColour)
            && showPercent == p.percent && showNextSession == p.nextSession
            && showLastTurn == p.lastTurn && separatorStyle == p.separator
        return same ? menuBarLook : nil
    }
    var showPercent: Bool = true
    var showLastTurn: Bool = false
    var showNextSession: Bool = true
    var showPieIcon: Bool = true
    /// The menu bar icon is the ring (the wheel in miniature) instead of the pie.
    var useRing: Bool = false

    /// Settings › Menu bar › Icon: Pie | Ring | Off, stored as the two flags above.
    var menuIcon: MenuIcon {
        get { !showPieIcon ? .off : (useRing ? .ring : .pie) }
        set { showPieIcon = newValue != .off; if newValue != .off { useRing = newValue == .ring } }
    }
    var separatorStyle: SeparatorStyle = .chevron
    /// "78.1%" instead of "79%", in the menu bar and on the main screen.
    var showDecimals: Bool = false
    var launchAtLogin: Bool = true

    static let defaultSettings = AppSettings()

    init() {}

    /// Every key is optional on disk, so a settings.json written by an older
    /// build (missing a newer key) keeps the user's choices instead of
    /// failing to decode and silently resetting everything to defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        // `try?`: an unknown theme name (from a newer build) falls back to the default.
        theme = (try? c.decodeIfPresent(AppTheme.self, forKey: .theme)) ?? d.theme
        layout = (try? c.decodeIfPresent(AppLayout.self, forKey: .layout)) ?? d.layout
        showPercent = try c.decodeIfPresent(Bool.self, forKey: .showPercent) ?? d.showPercent
        showLastTurn = try c.decodeIfPresent(Bool.self, forKey: .showLastTurn) ?? d.showLastTurn
        showNextSession = try c.decodeIfPresent(Bool.self, forKey: .showNextSession) ?? d.showNextSession
        showPieIcon = try c.decodeIfPresent(Bool.self, forKey: .showPieIcon) ?? d.showPieIcon
        useRing = try c.decodeIfPresent(Bool.self, forKey: .useRing) ?? d.useRing
        separatorStyle = try c.decodeIfPresent(SeparatorStyle.self, forKey: .separatorStyle) ?? d.separatorStyle
        showDecimals = try c.decodeIfPresent(Bool.self, forKey: .showDecimals) ?? d.showDecimals
        launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        textScale = try c.decodeIfPresent(Double.self, forKey: .textScale) ?? d.textScale
        showModelUsage = try c.decodeIfPresent(Bool.self, forKey: .showModelUsage) ?? d.showModelUsage
        planPosition = (try? c.decodeIfPresent(PlanPosition.self, forKey: .planPosition)) ?? d.planPosition
        showBurn = try c.decodeIfPresent(Bool.self, forKey: .showBurn) ?? d.showBurn
        showResets = try c.decodeIfPresent(Bool.self, forKey: .showResets) ?? d.showResets
        showAPICredits = try c.decodeIfPresent(Bool.self, forKey: .showAPICredits) ?? d.showAPICredits
        showCredits = try c.decodeIfPresent(Bool.self, forKey: .showCredits) ?? d.showCredits
        pieColour = (try? c.decodeIfPresent(PieColour.self, forKey: .pieColour)) ?? d.pieColour
        menuBarLook = (try? c.decodeIfPresent(MenuBarLook.self, forKey: .menuBarLook)) ?? d.menuBarLook
    }
}



let settingsFileURL: URL = {
    let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("ClaudeUsageMonitor")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent("settings.json")
}()

func loadSettings() -> AppSettings {
    guard let data = try? Data(contentsOf: settingsFileURL),
          let decoded = try? JSONDecoder().decode(AppSettings.self, from: data)
    else { return .defaultSettings }
    return decoded
}

func saveSettings(_ settings: AppSettings) {
    guard let data = try? JSONEncoder().encode(settings) else { return }
    try? data.write(to: settingsFileURL)
}

// MARK: - The wheel's palette, shared with the menu bar
//
// One definition of the wheel's colours. The popover's wheel and the menu
// bar's pie both read it, so the menu bar always shows the colours of the
// version of the app in use. Change the colours here and both follow.

enum WheelPalette {
    /// The arc, from 12 o'clock clockwise: teal → violet → pink.
    static let stops: [(r: CGFloat, g: CGFloat, b: CGFloat)] = [
        (0.369, 0.918, 0.831), // #5EEAD4
        (0.655, 0.545, 0.980), // #A78BFA
        (0.957, 0.447, 0.714), // #F472B6
    ]

    static var colors: [Color] { stops.map { Color(red: $0.r, green: $0.g, blue: $0.b) } }

    /// Fills `path` (y-up drawing coordinates) with a smooth conic gradient
    /// running clockwise from `startAngle` (degrees, 90 = 12 o'clock). Drawn
    /// per pixel, so the colours blend continuously. `spanFilled`: the whole
    /// teal → violet → pink fits into `sweep`; otherwise it spans the circle.
    static func fillConic(_ path: CGPath, center: CGPoint, radius: CGFloat, startAngle: CGFloat, sweep: CGFloat, spanFilled: Bool) {
        guard let ctx = NSGraphicsContext.current?.cgContext, sweep > 0 else { return }
        let span = spanFilled ? max(sweep, 0.5) : 360
        let px = 96                                   // gradient image size: plenty for a 16 pt icon at 2×
        guard let bitmap = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        let half = CGFloat(px) / 2
        for j in 0..<px {
            for i in 0..<px {
                let dx = CGFloat(i) + 0.5 - half, dy = CGFloat(j) + 0.5 - half   // y-up: bitmap contexts draw bottom-up
                var deg = startAngle - atan2(dy, dx) * 180 / .pi                  // clockwise distance from start
                deg = deg.truncatingRemainder(dividingBy: 360); if deg < 0 { deg += 360 }
                let c = nsColor(at: min(deg / span, 1))
                bitmap.setFillColor(red: c.redComponent, green: c.greenComponent, blue: c.blueComponent, alpha: 1)
                bitmap.fill(CGRect(x: i, y: j, width: 1, height: 1))
            }
        }
        guard let image = bitmap.makeImage() else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        ctx.restoreGState()
    }

    /// The colour at a point round the circle, 0…1 from 12 o'clock, as the
    /// wheel's angular gradient draws it (stops spread evenly over 360°).
    static func nsColor(at fraction: CGFloat) -> NSColor {
        let t = min(max(fraction, 0), 1) * CGFloat(stops.count - 1)
        let i = min(Int(t), stops.count - 2)
        let f = t - CGFloat(i)
        let a = stops[i], b = stops[i + 1]
        return NSColor(red: a.r + (b.r - a.r) * f, green: a.g + (b.g - a.g) * f, blue: a.b + (b.b - a.b) * f, alpha: 1)
    }

    /// Mock-ups only: squeeze the whole gradient into the filled part of the pie.
    nonisolated(unsafe) static var fullGradientInPie = false

    /// Whether the pie uses these colours: Settings › Menu bar › Pie colour.
    static var inUse: Bool { sharedMonitor.settings.pieColour != .legacy }
    static var gradientPie: Bool { sharedMonitor.settings.pieColour == .gradient }
}

// MARK: - Pie icon — fills clockwise from 12 o'clock as percent rises

struct PieSlice: Shape {
    var percent: Double // 0–100

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard percent > 0 else { return path }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        if percent >= 100 {
            path.addEllipse(in: rect)
            return path
        }
        path.move(to: center)
        let startAngle = Angle(degrees: -90)
        let endAngle = Angle(degrees: -90 + 360 * (percent / 100))
        // clockwise: false here actually sweeps visually clockwise, because
        // SwiftUI's view coordinate space has y pointing down.
        path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Renders the pie icon as a real bitmap rather than a live SwiftUI Shape.
/// MenuBarExtra's label area is small and finicky about custom Shape views
/// mixed with Text in an HStack — sizing collapses unpredictably. A fixed-size
/// NSImage has an unambiguous intrinsic size and renders reliably there.
/// Drawn icons, reused: the menu bar asks for the same image on every update.
nonisolated(unsafe) private var iconCache: [String: NSImage] = [:]

func renderPieIconImage(percent: Double, diameter: CGFloat = 16, trailingGap: CGFloat = 6, rotationOffset: CGFloat = 0) -> NSImage {
    let key = "pie|\(Int(percent.rounded()))|\(diameter)|\(trailingGap)|\(sharedMonitor.settings.pieColour.rawValue)"
    if rotationOffset == 0, let hit = iconCache[key] { return hit }
    let image = drawPieIconImage(percent: percent, diameter: diameter, trailingGap: trailingGap, rotationOffset: rotationOffset)
    if rotationOffset == 0 { if iconCache.count > 400 { iconCache.removeAll() }; iconCache[key] = image }
    return image
}

func cachedIcon(_ key: String, _ draw: () -> NSImage) -> NSImage {
    if let hit = iconCache[key] { return hit }
    let image = draw()
    if iconCache.count > 400 { iconCache.removeAll() }
    iconCache[key] = image
    return image
}

private func drawPieIconImage(percent: Double, diameter: CGFloat, trailingGap: CGFloat, rotationOffset: CGFloat) -> NSImage {
    // Canvas is wider than the circle itself — the extra trailing space is
    // baked into the bitmap so there's reliable breathing room before the
    // title text, regardless of how NSStatusBarButton spaces image vs title.
    let canvasWidth = diameter + trailingGap
    let image = NSImage(size: NSSize(width: canvasWidth, height: diameter))
    image.lockFocus()

    let inset: CGFloat = 1.2
    let ovalRect = NSRect(x: inset, y: inset, width: diameter - inset * 2, height: diameter - inset * 2)
    // NSColor.labelColor resolves against whatever appearance is active in
    // this drawing context (typically light/black by default), not the menu
    // bar's actual dark appearance — at 0.35 alpha it was essentially
    // invisible there. A fixed light gray at higher opacity reads reliably
    // against the menu bar.
    NSColor(calibratedWhite: 0.88, alpha: 0.85).setStroke()
    let ring = NSBezierPath(ovalIn: ovalRect)
    ring.lineWidth = 1.4
    ring.stroke()

    let clamped = min(max(percent, 0), 100)
    if clamped > 0 {
        let center = NSPoint(x: diameter / 2, y: diameter / 2)
        let radius = (diameter - inset * 2) / 2
        let sweep = CGFloat(clamped / 100) * 360
        let pie = NSBezierPath()
        pie.move(to: center)
        // y-up coordinate space here (NSImage lockFocus, not flipped):
        // 90° is already 12 o'clock, and clockwise:true sweeps downward
        // from there — exactly the "fills clockwise from the top" behavior.
        let startAngle: CGFloat = 90 + rotationOffset
        if WheelPalette.inUse {
            // Modern: one solid colour — the colour at the tip of the popover's
            // wheel for this level (teal low, violet mid, pink high). Only the
            // ring uses a gradient (Labern, 2026-12-03: "solid colours only").
            if WheelPalette.gradientPie {
                let shape = CGMutablePath()
                shape.move(to: center)
                shape.addArc(center: center, radius: radius, startAngle: startAngle * .pi / 180,
                             endAngle: (startAngle - sweep) * .pi / 180, clockwise: true)
                shape.closeSubpath()
                WheelPalette.fillConic(shape, center: center, radius: radius, startAngle: startAngle, sweep: sweep, spanFilled: true)
            } else {
                pie.appendArc(withCenter: center, radius: radius, startAngle: startAngle, endAngle: startAngle - sweep, clockwise: true)
                pie.close()
                WheelPalette.nsColor(at: CGFloat(clamped / 100)).setFill()
                pie.fill()
            }
        } else {
            pie.appendArc(withCenter: center, radius: radius, startAngle: startAngle, endAngle: startAngle - sweep, clockwise: true)
            pie.close()
            nsGaugeColor(for: clamped).setFill()
            pie.fill()
        }
    }

    image.unlockFocus()
    image.isTemplate = false
    return image
}

func nsGaugeColor(for percent: Double) -> NSColor {
    switch percent {
    case ..<50: return NSColor(red: 0.369, green: 0.918, blue: 0.831, alpha: 1)
    case 50..<80: return NSColor(red: 0.98, green: 0.75, blue: 0.35, alpha: 1)
    default: return NSColor(red: 0.96, green: 0.35, blue: 0.4, alpha: 1)
    }
}

struct MenuBarPieIcon: View {
    let percent: Double
    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.35), lineWidth: 1.3)
            if WheelPalette.inUse {
                PieSlice(percent: percent)
                    .fill(AngularGradient(colors: WheelPalette.colors, center: .center,
                                          startAngle: .degrees(-90), endAngle: .degrees(270)))
            } else {
                PieSlice(percent: percent).fill(gaugeColor(for: percent))
            }
        }
        .frame(width: 15, height: 15)
    }
}

// MARK: - Settings window

struct SettingsView: View {
    @ObservedObject var monitor: UsageMonitor

    private func binding<T>(_ keyPath: WritableKeyPath<AppSettings, T>) -> Binding<T> {
        Binding(
            get: { monitor.settings[keyPath: keyPath] },
            set: { newValue in
                monitor.settings[keyPath: keyPath] = newValue
                monitor.persistSettings()
            }
        )
    }

    private func applyPreset(percent: Bool, lastTurn: Bool, nextSession: Bool) {
        monitor.settings.showPercent = percent
        monitor.settings.showLastTurn = lastTurn
        monitor.settings.showNextSession = nextSession
        monitor.persistSettings()
    }

    var body: some View {
        ZStack {
            AppBackground()
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 24) {
                Text("Settings").font(.system(size: 24, weight: .bold)).foregroundStyle(.white)

                VStack(alignment: .leading, spacing: 8) {
                    Text("APPEARANCE").font(.system(size: 14, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                    Picker("", selection: binding(\.theme)) {
                        ForEach(AppTheme.allCases, id: \.self) { theme in
                            Text(theme.label).tag(theme)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Picker("", selection: binding(\.layout)) {
                        ForEach(AppLayout.allCases, id: \.self) { layout in
                            Text(layout.label).tag(layout)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    TextScaleSlider(scale: binding(\.textScale))
                        .padding(.top, 6)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("MENU BAR TEXT — QUICK PRESETS")
                        .font(.system(size: 14, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                    HStack(spacing: 8) {
                        Button("Just %") { applyPreset(percent: true, lastTurn: false, nextSession: false) }
                        Button("% + last turn") { applyPreset(percent: true, lastTurn: true, nextSession: false) }
                        Button("% + next session") { applyPreset(percent: true, lastTurn: false, nextSession: true) }
                        Button("Everything") { applyPreset(percent: true, lastTurn: true, nextSession: true) }
                    }
                    .buttonStyle(.bordered)
                    .tint(.accentViolet)
                    .font(.system(size: 14))
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("FINE CONTROL").font(.system(size: 14, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                    Toggle("Show percentage", isOn: binding(\.showPercent))
                    Toggle("Show last turn's impact (+X%)", isOn: binding(\.showLastTurn))
                    Toggle("Show next session reset time", isOn: binding(\.showNextSession))
                }
                .font(.system(size: 15))
                .toggleStyle(.checkbox)
                .foregroundStyle(.white.opacity(0.9))

                VStack(alignment: .leading, spacing: 8) {
                    Text("SEPARATOR").font(.system(size: 14, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                    Picker("", selection: binding(\.separatorStyle)) {
                        ForEach(SeparatorStyle.allCases, id: \.self) { style in
                            Text("\(style.glyph)  \(style.label)").tag(style)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                Divider().background(Color.white.opacity(0.1))

                VStack(alignment: .leading, spacing: 12) {
                    Text("ICON").font(.system(size: 14, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                    Toggle("Pie icon — fills clockwise as usage rises", isOn: binding(\.showPieIcon))
                        .font(.system(size: 15))
                        .toggleStyle(.checkbox)
                        .foregroundStyle(.white.opacity(0.9))
                    HStack(spacing: 14) {
                        ForEach([10.0, 35.0, 64.0, 92.0], id: \.self) { p in
                            VStack(spacing: 5) {
                                MenuBarPieIcon(percent: p).frame(width: 24, height: 24)
                                Text("\(Int(p))%").font(.system(size: 13)).foregroundStyle(.white.opacity(0.5))
                            }
                        }
                    }
                    .padding(.top, 4)
                }

                Divider().background(Color.white.opacity(0.1))

                VStack(alignment: .leading, spacing: 12) {
                    Text("STARTUP").font(.system(size: 14, weight: .bold)).foregroundStyle(.white.opacity(0.5))
                    Toggle("Launch at login", isOn: Binding(
                        get: { monitor.settings.launchAtLogin },
                        set: { newValue in
                            monitor.settings.launchAtLogin = newValue
                            monitor.persistSettings()
                            if newValue {
                                try? SMAppService.mainApp.register()
                            } else {
                                try? SMAppService.mainApp.unregister()
                            }
                        }
                    ))
                    .font(.system(size: 15))
                    .toggleStyle(.checkbox)
                    .foregroundStyle(.white.opacity(0.9))
                }

                Text("Preview: \(monitor.menuBarText.isEmpty ? "(icon only)" : monitor.menuBarText)")
                    .font(.system(size: 15, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .padding(28)
        }
        .frame(width: 460)
    }
}

/// Esc closes it, wherever the keyboard focus is.
final class EscClosingWindow: NSWindow {
    override func cancelOperation(_ sender: Any?) { close() }
    override var canBecomeKey: Bool { true }
}

final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?

    /// The window follows the page's height, keeping its top edge where it is,
    /// so rows appearing or going (Pie colour, Model Usage) never move the page.
    private var settingsWatch: AnyCancellable?

    /// The page's natural height, drawn off-screen: independent of the window.
    static func pageHeight(_ monitor: UsageMonitor) -> CGFloat {
        // A hosting view that is in no window has no title-bar inset, so its
        // fitting size is exactly the page. Layout only, no drawing: cheap.
        let probe = NSHostingView(rootView: LiveSettingsView(monitor: monitor, scrolls: false).environment(\.colorScheme, .dark))
        probe.frame.size.width = 420
        return probe.fittingSize.height
    }

    private func fit(height wanted: CGFloat) {
        guard let window, wanted > 0 else { return }
        // Never taller than the screen below the window's top: the page scrolls instead.
        let visible = (window.screen ?? NSScreen.main)?.visibleFrame
        let room = visible.map { min(window.frame.maxY, $0.maxY) - $0.minY - 8 } ?? wanted
        let height = min(wanted, room)
        guard abs(window.frame.height - height) > 0.5 else { return }
        var f = window.frame
        f.origin.y = f.maxY - height
        f.size.height = height
        window.setFrame(f, display: true, animate: false)
    }

    /// Settings closes when it loses focus, like a popover. ⌘W and Esc close it too.
    func windowDidResignKey(_ notification: Notification) {
        // Close when the user goes to another app; stay open when focus moves to
        // one of Usage's own windows (Feedback, the Manual).
        DispatchQueue.main.async { [weak self] in
            if !NSApp.isActive { self?.window?.close() }
        }
    }
    private var appResignObserver: NSObjectProtocol?
    private var anchorProvider: (() -> NSRect?)?
    private var side = WindowSide.left

    /// Keeps Settings beside the popover, never under it. The popover floats above every
    /// window, grows with Size and moves with the menu bar item: at 130% it covered the
    /// slider that had just been dragged, and every switch on the right (2026-12-21).
    private func keepClearOfPopover() {
        guard let window, window.isVisible, let anchor = anchorProvider?(),
              window.frame.intersection(anchor).width > 20 else { return }
        // Not while the Size slider is being dragged: it reads the pointer in the window's
        // own coordinates, so moving the window under it would drag the value along.
        guard NSEvent.pressedMouseButtons == 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.keepClearOfPopover() }
            return
        }
        positionWindow(window, relativeTo: anchor, side: side)
    }

    func show(monitor: UsageMonitor, anchorFrame: NSRect?, side: WindowSide) {
        anchorProvider = { [weak monitor] in monitor?.anchorFrameProvider?() }
        self.side = side
        if let window = window {
            // Beside the popover as it is now, not where it was the first time: the menu
            // bar item moves as its title and its neighbours change, and the window used
            // to come back where it first opened, under the popover or well away from it.
            if !window.isVisible {
                positionWindow(window, relativeTo: anchorFrame, side: side)
                fit(height: Self.pageHeight(monitor))
            }
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let hosting = NSHostingController(rootView: LiveSettingsView(
            monitor: monitor,
            onClose: { [weak self] in self?.window?.close() }))
        // When a setting changes (rows may appear or go), measure the page
        // off-screen and fit the window to it. Measuring inside the window made a
        // loop: each resize changed the measurement, which resized it again.
        settingsWatch = monitor.$settings
            .map { _ in () }
            .debounce(for: .milliseconds(60), scheduler: DispatchQueue.main)   // rapid clicks → one resize
            .sink { [weak self] in
                self?.fit(height: Self.pageHeight(monitor))
                // Once the popover has taken its new size, and again once the menu bar
                // item (which it hangs from) has settled at its new width.
                for delay in [0.3, 1.2] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.keepClearOfPopover() }
                }
            }
        hosting.sizingOptions = []
        if #available(macOS 13.3, *) { hosting.safeAreaRegions = [] }  // no hidden-title-bar inset: the page is the window
        let window = EscClosingWindow(contentViewController: hosting)
        // No title bar and no window buttons: the black page runs to the top
        // edge. It closes when it loses focus (see windowDidResignKey).
        window.title = "Usage Settings"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.delegate = self
        // Going to another app closes Settings, like a popover.
        appResignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.window?.close() }
        applyDarkAppearance(window)
        // NSWindow(contentViewController:) can pick up a stale/default frame
        // before SwiftUI's `.frame()` modifier has actually laid out — fixing
        // the content size here guarantees positionWindow's width math (which
        // subtracts width for the .left side) sees the real size.
        // The page's own height, measured outside any window (a window adds its
        // hidden title bar's height to fittingSize, which left an empty band).
        let pageSize = MainActor.assumeIsolated {
            ImageRenderer(content: LiveSettingsView(monitor: monitor, scrolls: false).environment(\.colorScheme, .dark)).nsImage?.size
        }
        // The frame, not the content size: macOS adds the (hidden) title bar's
        // height to a content size, which left a 38 pt band at the foot.
        let size = pageSize ?? hosting.view.fittingSize
        window.setFrame(NSRect(origin: window.frame.origin, size: size), display: false)
        window.makeKeyAndOrderFront(nil)
        positionWindow(window, relativeTo: anchorFrame, side: side)
        fit(height: size.height)                                       // clamp to the screen once placed
        self.window = window
        NSApp.activate(ignoringOtherApps: true)
    }
}
