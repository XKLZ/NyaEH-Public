import SwiftUI

/// Leave room to reach each end without exiting the fixed hit target.
enum BookDetailTitlePan {
    nonisolated static func fraction(x: CGFloat, width: CGFloat) -> CGFloat {
        guard width > 0 else { return 0 }
        return min(1, max(0, (x / width - 0.1) / 0.8))
    }

    nonisolated static func offset(textWidth: CGFloat, width: CGFloat, fraction: CGFloat) -> CGFloat {
        -max(0, textWidth - width) * fraction
    }
}

struct BookDetailHeroTitle: View {
    let title: String
    let subtitle: String?
    let mode: BookTitleDisplayMode
    let themeColor: Color
    let layout: BookDetailHeroMotionMetrics.Layout
    let actions: BookDetailHeroActions
    let reading: BookDetailReadingStatus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pointerFraction: CGFloat?

    var body: some View {
        let frame = layout.titleFrame
        let travel = layout.compactControlsOpacity
        let scale = layout.expandedScale + (1 - layout.expandedScale) * travel
        let width = max(0, layout.expandedTitleWidth + (frame.width - 90 - layout.expandedTitleWidth) * travel)
        let font = layout.titleFontSize + (17 - layout.titleFontSize) * travel
        let y = frame.minY + layout.titleCenterY * layout.expandedScale
        let hint = actions.localizer.string(BookDetailTitleModeHint.titleKey(for: mode))
        let expanded = layout.expandedScale == 1 && !layout.isCompact
        VStack(alignment: .leading, spacing: 4) {
            Button(action: actions.onCycleTitle) {
                titleLabel(width: width, font: font, preview: expanded && pointerFraction != nil)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(layout.isCompact ? title + "\n" + hint : "")
            .accessibilityLabel(title)
            .accessibilityHint([subtitle, hint].compactMap { $0 }.joined(separator: "\n"))
            .accessibilityIdentifier(layout.isCompact ? "detail.compact.title" : "detail.hero.title")
            .contextMenu {
                Button(actions.localizer.string(.copyTitle), systemImage: "doc.on.doc") { actions.onMenu(.copyTitle) }
            }
            .onContinuousHover { phase in
                if expanded, case .active(let point) = phase {
                    pointerFraction = BookDetailTitlePan.fraction(x: point.x, width: width)
                } else {
                    pointerFraction = nil
                }
            }
            .onChange(of: expanded) { if !expanded { pointerFraction = nil } }
            .onDisappear { pointerFraction = nil }
            if travel > 0 {
                Text(reading.description(actions.localizer, compact: true))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                    .opacity(travel)
            }
        }
        .frame(width: width, alignment: .leading)
        .scaleEffect(scale)
        .position(x: frame.minX + width * scale / 2, y: y + (frame.midY - y) * travel)
    }

    private func titleLabel(width: CGFloat, font: CGFloat, preview: Bool) -> some View {
        let secondarySize = min(17, max(12, font * 0.65))
        let secondaryHeight = subtitle == nil ? 0 : ceil(secondarySize * 1.35) + (font < 18 ? 2 : 6)
        let height = min(layout.titleSlotHeight, ceil(font * 2.65) + secondaryHeight)
        return VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .vertical) {
                Text(verbatim: title)
                    .lineLimit(layout.isCompact ? 1 : (preview ? nil : 2))
                    .minimumScaleFactor(preview || layout.isCompact ? 1 : max(0.72, 13 / font))
                    .allowsTightening(true)
                    .fixedSize(horizontal: false, vertical: true)
                panningLine(title, width: width)
            }
            .font(.system(size: font, weight: .semibold))
            .foregroundStyle(preview ? themeColor : Color.primary)
            .multilineTextAlignment(.leading)
            .frame(width: width, alignment: .leading)

            if let subtitle, !layout.isCompact {
                ViewThatFits(in: .horizontal) {
                    Text(verbatim: subtitle).fixedSize()
                    panningLine(subtitle, width: width)
                }
                .font(.system(size: secondarySize, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: width, height: preview ? secondaryHeight : 0, alignment: .bottomLeading)
                .opacity(preview ? 1 : 0)
                .layoutPriority(1)
            }
        }
        .frame(width: width, height: layout.isCompact ? nil : height, alignment: .leading)
        .clipped()
        .animation(reduceMotion ? nil : .smooth(duration: 0.26), value: preview)
    }

    /// Read the glyph width without feeding geometry back into layout.
    /// Each language has its own travel distance.
    private func panningLine(_ text: String, width: CGFloat) -> some View {
        let fraction = pointerFraction ?? 0
        return Text(verbatim: text)
            .fixedSize()
            .visualEffect { content, proxy in
                content.offset(x: BookDetailTitlePan.offset(textWidth: proxy.size.width,
                                                           width: width, fraction: fraction))
            }
            .frame(width: width, alignment: .leading)
            .mask {
                LinearGradient(stops: [
                    .init(color: fraction > 0 ? .clear : .black, location: 0),
                    .init(color: .black, location: 0.04),
                    .init(color: .black, location: 0.96),
                    .init(color: fraction < 1 ? .clear : .black, location: 1)
                ], startPoint: .leading, endPoint: .trailing)
            }
    }
}
