import SwiftUI

/// Coordinates are in the full-bleed topic viewport, including the area under the sidebar.
struct TopicPageGeometry: Equatable {
    let width: CGFloat
    let sidebar: CGFloat
    let height: CGFloat
    var safeWidth: CGFloat { max(0, width - sidebar) }
    var margin: CGFloat { (safeWidth < 620 ? 18 : 34) + max(0, (safeWidth - 1540) / 2) }
    var leading: CGFloat { sidebar + margin }
    var readableWidth: CGFloat { max(0, safeWidth - 2 * margin) }
}

extension EnvironmentValues {
    @Entry var topicPageGeometry = TopicPageGeometry(width: 0, sidebar: 0, height: 0)
}

struct TopicShelfLayout: Equatable {
    let count: Int
    let capacity: Int

    init(count: Int, usableWidth: CGFloat) {
        self.count = count
        let singleWidth = WorkCharacterShelfMetrics.cardMetrics(usesDoubleRow: false).cardWidth
        capacity = max(1, Int(floor((max(0, usableWidth) + 20) / (singleWidth + 20))))
    }

    struct ReflowKey: Hashable {
        let capacity: Int
        let doubleRow: Bool
    }
    var reflowKey: ReflowKey { ReflowKey(capacity: capacity, doubleRow: doubleRow) }
    var doubleRow: Bool { count > capacity }
    var metrics: BookCardMetrics { WorkCharacterShelfMetrics.cardMetrics(usesDoubleRow: doubleRow) }
    var spacing: CGFloat { doubleRow ? 16 : 20 }
    var stride: CGFloat { metrics.cardWidth + spacing }
    var columns: Int { count / (2 * capacity) * capacity + min(capacity, count % (2 * capacity)) }
    func indices(column: Int) -> [Int] {
        guard (0..<columns).contains(column) else { return [] }
        let first = (column / capacity) * (2 * capacity) + column % capacity
        return first + capacity < count ? [first, first + capacity] : [first]
    }

    func column(containing index: Int) -> Int { index / (2 * capacity) * capacity + index % capacity }

    func firstIndex(offset: CGFloat) -> Int? {
        guard columns > 0 else { return nil }
        let column = min(columns - 1, Int(floor((max(0, offset) + spacing) / stride)))
        return indices(column: column).first
    }

    func height(fields: BookCardFields) -> CGFloat {
        WorkCharacterShelfMetrics.carouselHeight(metrics: metrics, usesDoubleRow: doubleRow, fields: fields)
    }

    func nameplateHeight(viewportHeight: CGFloat, singlePanel: Bool, fields: BookCardFields) -> CGFloat {
        guard singlePanel else { return 64 }
        let remaining = viewportHeight - WorkTopicHeaderMetrics.topInset - 14 - 8 - height(fields: fields)
        return min(96, max(64, remaining))
    }
}

struct TopicShelfSkeleton: View {
    let layout: TopicShelfLayout
    let width: CGFloat
    let leading: CGFloat
    let trailing: CGFloat
    let position: WorkTopicScrollMemory?
    let slots: [WorkTopicBookSlot]
    @Environment(\.bookCardFields) private var fields

    var body: some View {
        let step = layout.stride
        let limit = max(0, leading + trailing + CGFloat(layout.columns) * step - layout.spacing - width)
        let x = position?.restoredOffset(in: layout, slots: slots, limit: limit) ?? 0
        let first = max(0, Int(floor((x - leading) / step)))
        let end = min(layout.columns, first + Int(ceil(width / step)) + 2)
        HStack(alignment: .top, spacing: layout.spacing) {
            ForEach(first..<max(first, end), id: \.self) { column in
                VStack(spacing: WorkCharacterShelfMetrics.doubleRowSpacing) {
                    ForEach(layout.indices(column: column), id: \.self) { _ in
                        TopicShelfCardPlaceholder(metrics: layout.metrics, fields: fields)
                    }
                }
            }
        }
        .fixedSize()
        .padding(.top, WorkCharacterShelfMetrics.verticalCardPadding / 2)
        .offset(x: leading + CGFloat(first) * step - x)
        .frame(width: width, height: layout.height(fields: fields), alignment: .topLeading)
        .clipped()
        .accessibilityHidden(true)
    }
}

struct TopicSelectorTrailingInset: ViewModifier {
    @Environment(\.topicPageGeometry) private var page
    func body(content: Content) -> some View { content.padding(.trailing, page.margin) }
}

struct CharacterNameplateSizing {
    let count: Int
    let singlePanel: Bool

    func height(in viewport: TopicPageGeometry, fields: BookCardFields) -> CGFloat {
        TopicShelfLayout(count: count, usableWidth: viewport.readableWidth)
            .nameplateHeight(viewportHeight: viewport.height, singlePanel: singlePanel, fields: fields)
    }
}

/// Origins are relative to the first nameplate. Reading and scroll restoration use the same panel heights.
struct CharacterPanelGeometry {
    let origins: [CGFloat]
    let height: CGFloat

    init(sections: [CharacterWorkBookSection], viewport: TopicPageGeometry, fields: BookCardFields,
         unmatchedExpanded: Bool?, sizing: [String: CharacterNameplateSizing]) {
        var positions: [CGFloat] = []
        var y: CGFloat = 0
        for section in sections {
            if !positions.isEmpty { y += 24 }
            positions.append(y)
            let nameplate = sizing[section.id] ?? CharacterNameplateSizing(count: section.bookCount, singlePanel: sections.count == 1)
            y += nameplate.height(in: viewport, fields: fields)
            if section.work != nil || (unmatchedExpanded ?? (sections.count == 1)) {
                y += 8 + TopicShelfLayout(count: section.bookCount, usableWidth: viewport.readableWidth).height(fields: fields)
            }
        }
        origins = positions
        height = y
    }

}

struct CharacterPanelScrollGeometry: Equatable {
    static let gap: CGFloat = 8
    static let emptyID = "empty"
    let expandedHeight: CGFloat
    var travel: CGFloat { expandedHeight + Self.gap }

    init(viewportHeight: CGFloat) {
        expandedHeight = WorkTopicHeaderMetrics(viewportHeight: viewportHeight, offset: 0).expandedHeight
    }

    /// Initially all travel sits before the first compact nameplate and outside the viewport.
    /// As a panel opens, that same height moves into its header, leaving document height stable.
    func expansion(offset: CGFloat, anchor: CharacterPanelScrollAnchor?) -> CGFloat {
        let compact = anchor?.compactOffset ?? travel
        let distance = anchor?.distance(in: self) ?? travel
        if offset >= compact - 1 { return 0 }
        if offset <= compact - distance + 1 { return 1 }
        return (compact - offset) / distance
    }

    func maximumOffset(contentHeight: CGFloat, viewportHeight: CGFloat) -> CGFloat {
        travel + max(0, WorkTopicHeaderMetrics.topInset + contentHeight + 14 - viewportHeight)
    }

    func anchor(for id: String, origin: CGFloat, nameplateHeight: CGFloat, currentOffset: CGFloat, viewportHeight: CGFloat) -> CharacterPanelScrollAnchor {
        let compact = max(travel, currentOffset)
        let screenY = WorkTopicHeaderMetrics.topInset + travel + origin - compact
        // Keep the original plaque independently clickable below the expanded card.
        let reveal = max(0, screenY + travel + nameplateHeight + Self.gap - viewportHeight)
        return CharacterPanelScrollAnchor(sectionID: id, compactOffset: compact, reveal: reveal)
    }
}

struct CharacterPanelScrollAnchor: Equatable {
    var sectionID: String
    var compactOffset: CGFloat
    var reveal: CGFloat

    func distance(in geometry: CharacterPanelScrollGeometry) -> CGFloat {
        max(48, geometry.travel - reveal)
    }

    /// A partially visible starting row can require more lift than the native expansion range.
    /// Leave a usable scroll distance and transfer this small remainder to the document's bottom inset.
    func additionalLift(in geometry: CharacterPanelScrollGeometry, progress: CGFloat, offset: CGFloat) -> CGFloat {
        let remaining = max(0, reveal - (geometry.travel - distance(in: geometry)))
        return min(max(0, offset), remaining * progress)
    }
}
