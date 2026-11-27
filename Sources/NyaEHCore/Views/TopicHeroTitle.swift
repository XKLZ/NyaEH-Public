import AppKit
import CoreText
import SwiftUI

/// Line breaks belong to the two resting layouts. Neither text layer measures against a moving width.
struct TopicHeroTitleLayout: Equatable {
    let expanded: [String]
    let expandedPointSize: CGFloat
    let compact: [String]

    static func lines(_ title: String, width: CGFloat, pointSize: CGFloat) -> [String] {
        guard width > 0, !title.isEmpty else { return [] }
        let font = NSFont.boldSystemFont(ofSize: pointSize)
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let string = title as NSString
        let typesetter = CTTypesetterCreateWithAttributedString(NSAttributedString(string: title, attributes: attributes))
        var start = 0
        var result: [String] = []
        while start < string.length && result.count < 2 {
            var length = CTTypesetterSuggestLineBreak(typesetter, start, width)
            if length == 0 { length = string.rangeOfComposedCharacterSequence(at: start).length }
            let truncates = result.count == 1 && start + length < string.length
            if truncates {
                let ellipsisWidth = ("…" as NSString).size(withAttributes: attributes).width
                length = CTTypesetterSuggestLineBreak(typesetter, start, max(0, width - ellipsisWidth))
            }
            let line = string.substring(with: NSRange(location: start, length: length))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(line + (truncates ? "…" : ""))
            if truncates { break }
            start += length
        }
        return result
    }

    init(title: String, expandedWidth: CGFloat, compactWidth: CGFloat, fitsCharacterName: Bool = false) {
        var size: CGFloat = 48
        var full = Self.lines(title, width: expandedWidth, pointSize: size)
        while fitsCharacterName, full.last?.hasSuffix("…") == true, size > 28 {
            size -= 2
            full = Self.lines(title, width: expandedWidth, pointSize: size)
        }
        expandedPointSize = size
        expanded = full
        compact = Self.lines(title, width: compactWidth, pointSize: 18)
    }
}

@MainActor
private enum TopicTitleCache {
    static let entries: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 128
        return cache
    }()
    final class Entry {
        let layout: TopicHeroTitleLayout
        init(_ layout: TopicHeroTitleLayout) { self.layout = layout }
    }
    static func layout(title: String, widths: (expanded: CGFloat, compact: CGFloat), fitsCharacterName: Bool) -> TopicHeroTitleLayout {
        let key = "\(fitsCharacterName):\(widths.expanded):\(widths.compact):\(title)" as NSString
        if let entry = entries.object(forKey: key) { return entry.layout }
        let layout = TopicHeroTitleLayout(title: title, expandedWidth: widths.expanded, compactWidth: widths.compact, fitsCharacterName: fitsCharacterName)
        entries.setObject(Entry(layout), forKey: key)
        return layout
    }
}

/// Fit the rendered ink of either endpoint inside the *current* control slot.
/// The counts move alongside the title before the header reaches its compact height.
struct TopicTitlePlacement {
    let scale: CGFloat
    let top: CGFloat

    init(natural: CGSize, viewport: CGSize, preferredScale: CGFloat) {
        guard natural.width > 0, natural.height > 0 else { scale = 0; top = 0; return }
        scale = max(0, min(preferredScale, viewport.width / natural.width, viewport.height / natural.height))
        top = max(0, (viewport.height - natural.height * scale) / 2)
    }
}

struct TopicHeroTitle: View {
    let title: String
    let collapseProgress: CGFloat
    let expandedLineWidth: CGFloat?
    @Environment(\.topicPageGeometry) private var page

    init(title: String, presentation: WorkTopicHeaderMetrics) {
        self.title = title
        collapseProgress = presentation.progress
        expandedLineWidth = nil
    }

    init(title: String, expansion: CGFloat, expandedLineWidth: CGFloat) {
        self.title = title
        collapseProgress = 1 - expansion
        self.expandedLineWidth = expandedLineWidth
    }

    var body: some View {
        let widths = expandedLineWidth.map { (expanded: $0, compact: $0 * 18 / 48) }
            ?? WorkTopicHeroFrames.identityWidths(width: page.readableWidth)
        let layout = TopicTitleCache.layout(title: title, widths: widths, fitsCharacterName: expandedLineWidth != nil)
        let blend = expandedLineWidth != nil || layout.expanded == layout.compact ? 0 : min(1, max(0, (collapseProgress - 0.40) / 0.20))
        let pointSize = layout.expandedPointSize + (18 - layout.expandedPointSize) * collapseProgress
        Canvas { context, viewport in
            draw(layout.expanded, fontSize: layout.expandedPointSize, preferredScale: pointSize / layout.expandedPointSize, opacity: 1 - blend, in: context, viewport: viewport)
            if blend > 0 { draw(layout.compact, fontSize: 18, preferredScale: pointSize / 18, opacity: blend, in: context, viewport: viewport) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .help(title)
    }

    private func draw(_ lines: [String], fontSize: CGFloat, preferredScale: CGFloat, opacity: Double,
                      in context: GraphicsContext, viewport: CGSize) {
        guard !lines.isEmpty, opacity > 0 else { return }
        let rows = lines.map { line in
            context.resolve(Text(verbatim: line).font(.system(size: fontSize, weight: .bold)).foregroundStyle(.primary))
        }
        let sizes = rows.map { $0.measure(in: CGSize(width: 100_000, height: 100_000)) }
        let natural = CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.reduce(0) { $0 + $1.height })
        let placement = TopicTitlePlacement(natural: natural, viewport: viewport, preferredScale: preferredScale)
        guard placement.scale > 0 else { return }
        var layer = context
        layer.opacity = opacity
        layer.translateBy(x: 0, y: placement.top)
        layer.scaleBy(x: placement.scale, y: placement.scale)
        var y: CGFloat = 0
        for (row, size) in zip(rows, sizes) {
            layer.draw(row, at: CGPoint(x: 0, y: y), anchor: .topLeading)
            y += size.height
        }
    }
}
