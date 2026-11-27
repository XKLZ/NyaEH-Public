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
        let remaining = viewportHeight - WorkTopicHeaderMetrics.topInset - WorkTopicHeaderMetrics.compactHeight
            - 28 - 8 - height(fields: fields)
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

/// The nameplate's document origin is the height of all preceding panels, plus constant header insets.
enum CharacterPanelAnchor {
    static func offset(current: CGFloat, old: [CharacterWorkBookSection], new: [CharacterWorkBookSection],
                       workID: Tag.DatabaseID, viewport: TopicPageGeometry, fields: BookCardFields,
                       unmatchedExpanded: Bool?, oldSizing: [String: CharacterNameplateSizing],
                       newSizing: [String: CharacterNameplateSizing]) -> CGFloat {
        let hero = WorkTopicHeaderMetrics(viewportHeight: viewport.height, offset: 0)
        guard current >= hero.travel else { return max(0, current) }
        func heights(_ sections: [CharacterWorkBookSection], sizing: [String: CharacterNameplateSizing]) -> (anchor: CGFloat?, total: CGFloat) {
            var anchor: CGFloat?
            var height: CGFloat = 0
            for (index, section) in sections.enumerated() {
                if index > 0 { height += 24 }
                if section.work?.id == workID { anchor = height }
                let shelf = TopicShelfLayout(count: section.bookCount, usableWidth: viewport.readableWidth)
                let nameplate = sizing[section.id] ?? CharacterNameplateSizing(count: section.bookCount, singlePanel: sections.count == 1)
                height += nameplate.height(in: viewport, fields: fields)
                if section.work != nil || (unmatchedExpanded ?? (sections.count == 1)) { height += 8 + shelf.height(fields: fields) }
            }
            return (anchor, height)
        }
        let previous = heights(old, sizing: oldSizing)
        let next = heights(new, sizing: newSizing)
        let maxOffset = max(hero.travel, hero.expandedHeight + WorkTopicHeaderMetrics.topInset + next.total + 28 - viewport.height)
        let delta = (next.anchor ?? 0) - (previous.anchor ?? 0)
        return min(maxOffset, max(hero.travel, current + delta))
    }
}
