import SwiftUI

struct CreatorSelectorLayout {
    static let minimumWidth: CGFloat = 112
    static let gap: CGFloat = 6
    static let cardHeight: CGFloat = 30
    static let maximumHeight = 2 * cardHeight + gap

    let rows: Int
    let columns: Int
    let baseWidth: CGFloat
    var height: CGFloat { CGFloat(rows) * Self.cardHeight + CGFloat(rows - 1) * Self.gap }

    init(width: CGFloat, count: Int, idealWidth: (Int) -> CGFloat) {
        let capacity = max(1, Int((width + Self.gap) / (Self.minimumWidth + Self.gap)))
        // Only the first viewport can determine whether a second row is needed.
        // The remaining names are measured as their columns appear in the scroller.
        let widths = (0..<min(count, 2 * capacity)).map { max(Self.minimumWidth, idealWidth($0)) }
        let singleWidth = widths.reduce(0, +) + CGFloat(max(0, count - 1)) * Self.gap
        rows = count <= 1 || (count <= capacity && singleWidth <= width) ? 1 : 2
        let rowCount = rows
        columns = (count + rows - 1) / rows
        let visible = min(columns, capacity)
        // Rows scroll together, but a wide name takes space only in its own row.
        let rowWidths = (0..<rowCount).compactMap { row -> CGFloat? in
            let items = (0..<visible).map { $0 * rowCount + row }.filter { $0 < count }
            guard !items.isEmpty else { return nil }
            var available = width - CGFloat(items.count - 1) * Self.gap
            var remaining = items.count
            for wide in items.map({ widths[$0] }).sorted(by: >) {
                guard wide > available / CGFloat(remaining) else { break }
                available -= wide
                remaining -= 1
            }
            return remaining > 0 ? available / CGFloat(remaining) : Self.minimumWidth
        }
        baseWidth = max(Self.minimumWidth, rowWidths.min() ?? Self.minimumWidth)
    }
}

struct CreatorSelectorFades: Equatable {
    let leading: CGFloat
    let trailing: CGFloat

    init(visibleRect: CGRect, contentWidth: CGFloat) {
        let limit = min(16, visibleRect.width / 2)
        let overflow = max(0, contentWidth - visibleRect.width)
        let offset = min(overflow, max(0, visibleRect.minX))
        leading = min(limit, offset)
        trailing = min(limit, overflow - offset)
    }
}

protocol TopicNameChoice: Identifiable where ID == WorkCreatorSection.ID {
    var title: String? { get }
    var count: Int { get }
    var inferred: Bool { get }
    var searchTag: TagDisplaySummary? { get }
}

extension WorkCreatorSection: TopicNameChoice {
    var title: String? { tag?.displayName }
    var count: Int { slots.count }
    var inferred: Bool { false }
}

extension CreatorTopicSection: TopicNameChoice {
    var id: WorkCreatorSection.ID { tag.map { .tag($0.id) } ?? .untagged }
    var title: String? { tag?.displayText }
    var count: Int { signed.count + associated.count }
    var searchTag: TagDisplaySummary? { tag }
}

extension WorkCreatorSection.ID {
    var accessibilitySuffix: String {
        switch self {
        case .tag(let id): String(id)
        case .untagged: "untagged"
        }
    }
}

struct UnifiedTopicCreatorSelector<Choice: TopicNameChoice>: View {
    let sections: [Choice]
    let dimension: UnifiedTopicSubpage
    let selected: WorkCreatorSection.ID?
    let width: CGFloat
    let expansion: CGFloat
    let navigation: CGRect?
    let localizer: AppLocalizer
    let onSearch: (TagDisplaySummary) -> Void
    let onDestination: (TagDisplaySummary) -> Void
    let onSelect: (WorkCreatorSection.ID) -> Void

    @Environment(\.browsingFocusEffectHidden) private var hidesBrowsingFocus
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var fades = CreatorSelectorFades(visibleRect: .zero, contentWidth: 0)
    @FocusState private var focused: Bool
    @State private var keyboardChoice: WorkCreatorSection.ID?

    var body: some View {
        let layout = CreatorSelectorLayout(width: width, count: sections.count) { index in
            let section = sections[index]
            return CreatorCard.idealWidth(title: title(section), count: section.count)
        }
        let extraHeight = CreatorSelectorLayout.maximumHeight - layout.height
        let offset = extraHeight * expansion / 2
        let hitArea = CGRect(x: 0, y: extraHeight / 2 + offset, width: width, height: layout.height)
        let obscured = navigation?.intersects(hitArea) == true
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                GlassEffectContainer(spacing: 1) {
                    if layout.rows == 1 {
                        // Every item fits. Keep its size and selection in this same layout pass
                        // when live resize moves cards out of the two lazy rows.
                        HStack(spacing: CreatorSelectorLayout.gap) {
                            ForEach(sections) { section in card(section, layout: layout) }
                        }
                    } else {
                        VStack(alignment: .leading, spacing: CreatorSelectorLayout.gap) {
                            ForEach(0..<2) { row in
                                let count = (sections.count + 1 - row) / 2
                                let entries = (0..<count).lazy.map { sections[2 * $0 + row] }
                                LazyHStack(spacing: CreatorSelectorLayout.gap) {
                                    ForEach(entries) { section in
                                        card(section, layout: layout)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .onScrollGeometryChange(for: CreatorSelectorFades.self) { geometry in
                CreatorSelectorFades(visibleRect: geometry.visibleRect, contentWidth: geometry.contentSize.width)
            } action: { _, newValue in fades = newValue }
            .scrollIndicators(.hidden)
            .frame(width: width, height: layout.height)
            .mask {
                HStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
                        .frame(width: fades.leading)
                    Rectangle().fill(.black)
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: fades.trailing)
                }
            }
            .contentShape(.rect)
            .clipped()
            .focusable(!obscured)
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return, .space]) { event in
                obscured ? .ignored : handleKey(event.key, rows: layout.rows)
            }
            .onChange(of: obscured) { _, hidden in
                if hidden { focused = false }
            }
            .onChange(of: focused) { _, active in
                if !active { keyboardChoice = nil }
                else if selected == nil { keyboardChoice = sections.first?.id }
            }
            .onChange(of: selected, initial: true) {
                if keyboardChoice != selected { keyboardChoice = nil }
                reveal(selected, proxy: proxy)
            }
            .onChange(of: keyboardChoice) { _, choice in reveal(choice, proxy: proxy) }
            .onChange(of: width) { reveal(keyboardChoice ?? selected, proxy: proxy) }
            .onChange(of: layout.rows) { reveal(keyboardChoice ?? selected, proxy: proxy) }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("unified.creatorSelector")
            .accessibilityHidden(obscured)
            .allowsHitTesting(!obscured)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { content in
                content.opacity(obscured ? 0 : 1)
            }
            .offset(y: offset)
        }
    }

    private func title(_ section: Choice) -> String {
        if let title = section.title { return title }
        let key: L10nKey = switch dimension {
        case .work: .creatorUntaggedWork
        case .character: .creatorUntaggedCharacter
        case .group: .unifiedUntaggedGroup
        case .artist, .overview: .unifiedUntaggedArtist
        }
        return localizer.string(key)
    }

    private func card(_ section: Choice, layout: CreatorSelectorLayout) -> some View {
        let name = title(section)
        let count = section.count
        let highlighted = keyboardChoice ?? (hidesBrowsingFocus ? nil : selected)
        return Button {
            focused = true
            keyboardChoice = nil
            onSelect(section.id)
        } label: {
            CreatorCard(title: name, count: count, baseWidth: layout.baseWidth,
                        selected: selected == section.id, keyboardFocus: focused && highlighted == section.id)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(section.inferred ? name + " · " + localizer.string(.creatorInferredRelation) : name)
        .accessibilityHint(section.inferred ? localizer.string(.creatorInferredRelation) : "")
        .accessibilityLabel(name)
        .accessibilityValue(localizer.workDetailBookCount(count))
        .accessibilityAddTraits(section.id == selected ? .isSelected : [])
        .accessibilityIdentifier("unified.\(dimension.rawValue).\(section.id.accessibilitySuffix)")
        .contextMenu {
            Button(localizer.string(.unifiedTopicSearch)) {
                if let tag = section.searchTag { onSearch(tag) }
            }
            .disabled(section.id == .untagged)
            .accessibilityIdentifier("unified.creator.search")
            if dimension == .artist || dimension == .group {
                Button(localizer.string(dimension == .artist ? .unifiedTopicGoToArtist : .unifiedTopicGoToGroup)) {
                    if let tag = section.searchTag { onDestination(tag) }
                }
                .disabled(section.id == .untagged)
                .accessibilityIdentifier("unified.creator.destination")
            }
        }
    }

    private func handleKey(_ key: KeyEquivalent, rows: Int) -> KeyPress.Result {
        guard let index = sections.firstIndex(where: { $0.id == (keyboardChoice ?? selected) }) else { return .ignored }
        let next: Int
        switch key {
        case .return, .space:
            onSelect(sections[index].id)
            return .handled
        case .leftArrow: next = max(index % rows, index - rows)
        case .rightArrow:
            let nextColumn = index - index % rows + rows
            next = nextColumn < sections.count ? min(index + rows, sections.count - 1) : index
        case .upArrow: next = index - index % rows
        case .downArrow: next = min(index - index % rows + rows - 1, sections.count - 1)
        default: return .ignored
        }
        keyboardChoice = sections[next].id
        return .handled
    }

    private func reveal(_ id: WorkCreatorSection.ID?, proxy: ScrollViewProxy) {
        guard let id, let index = sections.firstIndex(where: { $0.id == id }) else { return }
        let section = sections[index]
        let oversized = CreatorCard.idealWidth(title: title(section), count: section.count) > width
        proxy.scrollTo(id, anchor: oversized ? .leading : nil)
    }
}

private struct CreatorCard: View {
    let title: String
    let count: Int
    let baseWidth: CGFloat
    let selected: Bool
    let keyboardFocus: Bool

    @State private var hovered = false
    private static let nameFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    private static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    private static let inset: CGFloat = 10
    private static let dividerGap: CGFloat = 7

    static func idealWidth(title: String, count: Int) -> CGFloat {
        let name = ceil((title as NSString).size(withAttributes: [.font: nameFont]).width)
        let number = ceil((String(count) as NSString).size(withAttributes: [.font: numberFont]).width)
        return 2 * inset + name + 2 * dividerGap + 1 + max(12, number)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        HStack(spacing: 0) {
            Capsule()
                .fill(.primary)
                .frame(width: 3, height: 14)
                .opacity(selected ? 1 : 0)
                .frame(width: Self.inset)
                .accessibilityHidden(true)
            Text(verbatim: title).font(Font(Self.nameFont)).foregroundStyle(.primary)
                .lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            Rectangle().fill(.primary.opacity(0.22))
                .frame(width: 1, height: 13)
                .padding(.horizontal, Self.dividerGap)
            Text(verbatim: String(count)).font(Font(Self.numberFont)).foregroundStyle(.secondary)
                .fixedSize().frame(minWidth: 12)
        }
        .padding(.trailing, Self.inset)
        .frame(width: max(baseWidth, Self.idealWidth(title: title, count: count)), height: CreatorSelectorLayout.cardHeight)
        .glassEffect(.regular, in: shape)
        .overlay {
            ZStack {
                shape.fill(Color.primary.opacity(selected ? 0.08 : hovered ? 0.04 : 0))
                shape.strokeBorder(Color.primary.opacity(selected ? 0.52 : hovered ? 0.30 : 0.13),
                                   lineWidth: selected ? 1.4 : 0.6)
                if keyboardFocus {
                    shape.inset(by: 3).strokeBorder(Color.primary.opacity(0.65),
                                                   style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .contentShape(shape)
        .onHover { hovered = $0 }
    }
}
