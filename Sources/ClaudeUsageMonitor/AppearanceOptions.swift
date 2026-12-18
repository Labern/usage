import SwiftUI
import AppKit
import UsageCore

// MARK: - Mock-ups: four ways to choose the look
//
// Only for the renderer (`Usage --render`). Each shows the Appearance section
// of Settings with a different selector; the sample choice is Minimalist, Full.

enum AppearanceOption: String, CaseIterable { case words, pictures, oneRow, list }

struct AppearanceOptionSample: View {
    let option: AppearanceOption

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("APPEARANCE").font(Brand.sans(9.5)).tracking(1.4).foregroundStyle(Brand.muted)
            switch option {
            case .words: words
            case .pictures: pictures
            case .oneRow: oneRow
            case .list: list
            }
            HStack {
                Text("Size").font(Brand.sans(13)).foregroundStyle(Brand.ink)
                Spacer()
                TextScaleSlider(scale: .constant(1.0), compact: true)
            }
            .padding(.top, 4)
        }
        .padding(.horizontal, 28).padding(.vertical, 24)
        .frame(width: 420, alignment: .leading)
        .background(Brand.ground)
    }

    private func word(_ text: String, chosen: Bool, size: CGFloat = 14) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(text).font(Brand.sans(size)).foregroundStyle(chosen ? Brand.ink : Brand.muted)
            Rectangle().fill(chosen ? Brand.ink : Color.clear).frame(height: 1)
        }
        .fixedSize()
    }

    /// A: no row labels. The two looks as words; under Minimalist, its two layouts.
    private var words: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 22) {
                word("Legacy", chosen: false)
                word("Minimalist", chosen: true)
            }
            HStack(spacing: 18) {
                word("Full", chosen: true, size: 12.5)
                word("Centred", chosen: false, size: 12.5)
            }
            .padding(.leading, 84)
        }
    }

    /// B: three small pictures of the popover itself; click the one you want.
    private var pictures: some View {
        HStack(alignment: .top, spacing: 12) {
            thumb("Legacy", chosen: false) { LegacyThumb() }
            thumb("Minimalist", chosen: true) {
                ScaledToFit(scale: 0.27) { ParadoxPopoverContent(data: .sample, variant: .classicRight) }
            }
            thumb("Centred", chosen: false) {
                ScaledToFit(scale: 0.27) { ParadoxPopoverContent(data: .sample, variant: .centredStack) }
            }
        }
    }

    private func thumb<V: View>(_ name: String, chosen: Bool, @ViewBuilder _ picture: () -> V) -> some View {
        VStack(spacing: 8) {
            picture()
                .frame(width: 108, height: 150, alignment: .top)
                .clipped()
                .overlay(Rectangle().strokeBorder(chosen ? Brand.ink : Brand.hairline, lineWidth: chosen ? 1.5 : 1))
            Text(name).font(Brand.sans(12)).foregroundStyle(chosen ? Brand.ink : Brand.muted)
        }
    }

    /// C: one row of three words, no second row.
    private var oneRow: some View {
        HStack(spacing: 22) {
            word("Legacy", chosen: false)
            word("Minimalist", chosen: true)
            word("Centred", chosen: false)
        }
    }

    /// D: a short list, a dot beside the chosen one, a line saying what each is.
    private var list: some View {
        VStack(alignment: .leading, spacing: 12) {
            listRow("Legacy", "The original look, with its gradient", chosen: false)
            listRow("Minimalist", "Black. The wheel on the left", chosen: true)
            listRow("Centred", "Black. The wheel in the middle", chosen: false)
        }
    }

    private func listRow(_ name: String, _ detail: String, chosen: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Circle().strokeBorder(chosen ? Brand.ink : Brand.hairlineInk, lineWidth: 1)
                .background(Circle().fill(chosen ? Brand.ink : Color.clear).padding(3))
                .frame(width: 12, height: 12)
                .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(Brand.sans(13)).foregroundStyle(chosen ? Brand.ink : Brand.muted)
                Text(detail).font(Brand.sans(11)).foregroundStyle(Brand.muted)
            }
        }
    }
}

/// A small sketch of the Legacy popover for the picture selector: its gradient,
/// its bold title and its wheel.
private struct LegacyThumb: View {
    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [.bgDeep, .bgMid, .bgDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 8) {
                Text("Usage").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                ScaledToFit(scale: 0.4) { GaugeView(percent: 91) }
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 1).fill(Color.white.opacity(0.25)).frame(height: 3)
                }
            }
            .padding(9)
        }
    }
}
