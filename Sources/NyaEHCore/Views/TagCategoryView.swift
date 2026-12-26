// 本文件实现标签分类页，使用批量摘要和单层 LazyVGrid 减少大标签集合的滚动成本。

import AppKit
import SwiftUI

struct TagCategoryView: View {
    @Bindable var toolbarSelection: CategoryToolbarSelection
    @Bindable var store: TagDiscoveryStore
    let category: TagCategory
    let isActive: Bool
    let isTagTranslationEnabled: Bool
    @Binding var pageSize: Int
    @Binding var sortStrategy: TagSortStrategy
    @Binding var sortDirection: SortDirection
    let localizer: AppLocalizer
    let onSelectTag: (TagDisplaySummary) -> Void

    @State private var showsFollowedOnly = false
    @State private var page = 1
    @State private var presentation = TagCategoryPresentation()
    @State private var footerOverlayHeight = TagCategoryFloatingMetrics.defaultFooterHeight

    var body: some View {
        GeometryReader { _ in
            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(spacing: 0) {
                        tagScrollableContent

                        Color.clear
                            .frame(height: footerOverlayHeight + TagCategoryFloatingMetrics.contentGap)
                    }
                }

                VStack {
                    Spacer()
                    tagFooter
                        .padding(.horizontal, TagCategoryFloatingMetrics.horizontalPadding)
                        .padding(.bottom, TagCategoryFloatingMetrics.verticalPadding)
                        .padding(.top, 8)
                        .readTagCategoryFooterHeight()
                }
            }
            .background { Color(nsColor: .windowBackgroundColor).ignoresSafeArea(.container, edges: .top) }
        }
        .navigationTitle(localizer.string(category.titleKey))
        .focusedSceneValue(\.nyaehViewCommands, viewCommandContext)
        .onPreferenceChange(TagCategoryFooterHeightPreferenceKey.self) { height in
            guard height > 0 else {
                return
            }
            footerOverlayHeight = height
        }
        .onAppear {
            syncSelectedTab()
            rebuildPresentation()
        }
        .onChange(of: category) { _, _ in
            syncSelectedTab()
            resetPresentationPage()
        }
        .onChange(of: toolbarSelection.selectedTab) { _, _ in
            resetPresentationPage()
        }
        .onChange(of: toolbarSelection.displayMode) { _, _ in
            resetPresentationPage()
        }
        .onChange(of: toolbarSelection.selectedNamespaceGroup) { _, _ in
            resetPresentationPage()
        }
        .onChange(of: searchScope) { oldScope, newScope in
            toolbarSelection.searchText = TagCategorySearchScope.query(
                toolbarSelection.searchText,
                afterChangingFrom: oldScope,
                to: newScope
            )
        }
        .onChange(of: toolbarSelection.searchText) { _, _ in
            resetPresentationPage()
        }
        .onChange(of: showsFollowedOnly) { _, _ in
            resetPresentationPage()
        }
        .onChange(of: sortStrategy) { _, _ in
            resetPresentationPage()
        }
        .onChange(of: sortDirection) { _, _ in
            resetPresentationPage()
        }
        .onChange(of: isTagTranslationEnabled) { _, _ in
            resetPresentationPage()
        }
        .onChange(of: store.catalog.tagSummaryRevision) { _, _ in
            if isActive { rebuildPresentation() }
        }
        .onChange(of: isActive) { _, active in
            guard active else { return }
            // Detail routes keep this page mounted. An edit can invalidate its tag counts while covered.
            store.catalog.loadTagSummaries(for: category, isTagTranslationEnabled: isTagTranslationEnabled)
            rebuildPresentation()
        }
        .onChange(of: page) { _, _ in
            rebuildPresentation()
        }
        .onChange(of: pageSize) { _, _ in
            rebuildPresentation()
        }
        .task(id: "\(category.id)-\(isTagTranslationEnabled)") {
            syncSelectedTab()
            store.catalog.reloadTagSummaries(
                for: category,
                isTagTranslationEnabled: isTagTranslationEnabled
            )
            rebuildPresentation()
        }
    }

    private var viewCommandContext: NyaEHViewCommandContext {
        NyaEHViewCommandContext(
            canIncreaseCardSize: false,
            increaseCardSize: {},
            canDecreaseCardSize: false,
            decreaseCardSize: {},
            layout: nil,
            setLayout: { _ in },
            sortStrategy: sortStrategy,
            setSortStrategy: { sortStrategy = $0 },
            searchResultSortKey: nil,
            setSearchResultSortKey: { _ in },
            sortDirection: sortDirection,
            setSortDirection: { sortDirection = $0 }
        )
    }

    private var followedToggle: some View {
        Toggle(localizer.string(.tagFollowedOnly), isOn: $showsFollowedOnly)
            .toggleStyle(.checkbox)
            .controlSize(.small)
    }

    private var tagCountLabel: some View {
        Text(localizer.tagTotalCount(presentation.tagCount))
            .font(.callout)
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
    }

    private var tagFooter: some View {
        FloatingPaginationDock(
            page: $page,
            pageSize: $pageSize,
            itemCount: presentation.tagCount,
            showsPagination: FloatingPaginationPresentation.showsPagination(
                itemCount: presentation.tagCount
            ),
            localizer: localizer
        ) {
            tagCountLabel
        } trailingContent: {
            followedToggle
        } compactActions: {
            tagFooterCompactActions
        }
    }

    @ViewBuilder
    private var tagFooterCompactActions: some View {
        Text(localizer.tagTotalCount(presentation.tagCount))

        Divider()

        Toggle(localizer.string(.tagFollowedOnly), isOn: $showsFollowedOnly)
    }

    @ViewBuilder
    private var tagScrollableContent: some View {
        if store.catalog.isLoadingTagSummaries(
            for: category,
            isTagTranslationEnabled: isTagTranslationEnabled
        ) {
            ProgressView()
                .frame(maxWidth: .infinity, minHeight: 240)
        } else if let error = store.catalog.tagSummaryError(
            for: category,
            isTagTranslationEnabled: isTagTranslationEnabled
        ) {
            ContentUnavailableView(
                localizer.string(.noBooks),
                systemImage: "exclamationmark.triangle",
                description: Text(error)
            )
            .frame(maxWidth: .infinity, minHeight: 240)
        } else if presentation.tagCount == 0 {
            ContentUnavailableView(
                localizer.string(
                    isSearchActive ? .tagSearchNoResults : (showsFollowedOnly ? .tagNoFollowed : .tagNoTags)
                ),
                systemImage: isSearchActive ? "magnifyingglass" : (showsFollowedOnly ? "heart.fill" : category.systemImage),
                description: Text(localizer.string(
                    isSearchActive ? .tagSearchNoResultsDescription
                        : (showsFollowedOnly ? .tagNoFollowedDescription : .tagNoTagsDescription)
                ))
            )
            .frame(maxWidth: .infinity, minHeight: 240)
        } else {
            tagContent
        }
    }

    @ViewBuilder
    private var tagContent: some View {
        TagSummaryGrid(
            sections: presentation.sections,
            cardLayout: TagSummaryCardLayout.resolve(category: category, selectedTab: toolbarSelection.selectedTab),
            localizer: localizer,
            assetURL: store.catalog.tagVisualAssetURL(relativePath:),
            onSelectTag: onSelectTag,
            onToggleFollowed: { tag in
                store.catalog.setFollowed(
                    !tag.isFollowed,
                    for: tag,
                    isTagTranslationEnabled: isTagTranslationEnabled
                )
            },
            onImportForegroundImage: { imageData, tag in
                store.catalog.importDroppedTagImage(kind: .foreground, imageData: imageData, tag: tag)
            },
            onDropError: { message in
                store.catalog.loadError = message
            }
        )
        .padding(TagSummaryGridMetrics.contentPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func syncSelectedTab() {
        guard let defaultTab = category.defaultTab,
              !category.tabs.contains(toolbarSelection.selectedTab) else {
            return
        }
        toolbarSelection.selectedTab = defaultTab
    }

    private func rebuildPresentation() {
        if usesNamespaceGroupSubpages {
            let groups = groupedTagSummaries()
            toolbarSelection.namespaceGroups = groups.map(\.group)
            guard let group = syncSelectedNamespaceGroup(in: groups) else {
                updatePage(forItemCount: 0)
                presentation = TagCategoryPresentation()
                return
            }
            let tags = TagSummarySearch.filtered(
                groups.first { $0.group == group }?.tags ?? [],
                query: toolbarSelection.searchText
            )
            updatePage(forItemCount: tags.count)
            presentation = TagCategoryPresentation(tags: tags, page: page, pageSize: pageSize)
        } else {
            let tags = sorted(activeTags())
            updatePage(forItemCount: tags.count)
            presentation = TagCategoryPresentation(tags: tags, page: page, pageSize: pageSize)
        }
    }

    private func resetPresentationPage() {
        page = 1
        rebuildPresentation()
    }

    private func updatePage(forItemCount itemCount: Int) {
        let clampedPage = Pagination.clampedPage(page, itemCount: itemCount, pageSize: pageSize)
        if page != clampedPage {
            page = clampedPage
        }
    }

    private var usesNamespaceGroupSubpages: Bool {
        category == .tags && toolbarSelection.displayMode == .grouped
    }

    private var isSearchActive: Bool {
        !toolbarSelection.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var searchScope: TagCategorySearchScope {
        TagCategorySearchScope.resolve(
            category: category,
            tab: activeTab,
            displayMode: toolbarSelection.displayMode,
            group: toolbarSelection.selectedNamespaceGroup
        )
    }

    private func groupedTagSummaries() -> [(group: TagNamespaceGroup, tags: [TagDisplaySummary])] {
        TagNamespaceGroup.allCases.compactMap { group in
            let tags = sorted(
                store.catalog.tagSummaries(
                    for: group,
                    isTagTranslationEnabled: isTagTranslationEnabled
                ),
                applyingSearch: false
            )
            guard !tags.isEmpty else {
                return nil
            }
            return (group, tags)
        }
    }

    private func syncSelectedNamespaceGroup(
        in groups: [(group: TagNamespaceGroup, tags: [TagDisplaySummary])]
    ) -> TagNamespaceGroup? {
        let availableGroups = groups.map(\.group)
        if let selectedNamespaceGroup = toolbarSelection.selectedNamespaceGroup,
           availableGroups.contains(selectedNamespaceGroup) {
            return selectedNamespaceGroup
        }

        let firstGroup = availableGroups.first
        toolbarSelection.selectedNamespaceGroup = firstGroup
        return firstGroup
    }

    private func activeTags() -> [TagDisplaySummary] {
        let tags: [TagDisplaySummary]
        if category == .tags {
            tags = store.catalog.tagSummaries(
                for: category,
                isTagTranslationEnabled: isTagTranslationEnabled
            )
        } else if let activeTab {
            tags = store.catalog.tagSummaries(
                for: activeTab,
                isTagTranslationEnabled: isTagTranslationEnabled
            )
        } else {
            tags = []
        }
        return tags
    }

    private var activeTab: TagCategoryTab? {
        guard !category.tabs.isEmpty else {
            return nil
        }
        if category.tabs.contains(toolbarSelection.selectedTab) {
            return toolbarSelection.selectedTab
        }
        return category.defaultTab
    }

    private func sorted(_ tags: [TagDisplaySummary], applyingSearch: Bool = true) -> [TagDisplaySummary] {
        let followedTags = showsFollowedOnly ? tags.filter(\.isFollowed) : tags
        return TagSummarySorter.sorted(
            applyingSearch ? TagSummarySearch.filtered(followedTags, query: toolbarSelection.searchText) : followedTags,
            strategy: sortStrategy,
            direction: sortDirection
        )
    }
}

@MainActor @Observable
final class CategoryToolbarSelection {
    var selectedTab: TagCategoryTab
    var displayMode: TagNamespaceDisplayMode = .grouped
    var selectedNamespaceGroup: TagNamespaceGroup?
    var namespaceGroups: [TagNamespaceGroup] = []
    var searchText = ""

    init(category: TagCategory? = nil) {
        selectedTab = category?.defaultTab ?? .artist
    }
}

struct CategoryPageSwitcher: View {
    let category: TagCategory
    @Bindable var selection: CategoryToolbarSelection
    let compact: Bool
    let localizer: AppLocalizer
    @FocusState private var focusedSegment: String?

    private func segment<Option: CategoryToolbarOption>(_ option: Option, selected: Bool) -> CategoryToolbarSegment {
        CategoryToolbarSegment(symbol: option.toolbarSystemImage, title: compact ? nil : localizer.string(option.titleKey), selected: selected)
    }

    private var artwork: RootToolbarMark {
        if category == .tags {
            let options = TagNamespaceToolbarMenu.displayOrder.map { segment($0, selected: selection.displayMode == $0) }
            let hasMenu = TagNamespaceToolbarMenu.shouldShow(displayMode: selection.displayMode, hasGroups: !selection.namespaceGroups.isEmpty)
            return .category(options, namespace: hasMenu ? selection.selectedNamespaceGroup?.toolbarSystemImage : nil)
        }
        return .category(category.tabs.map { segment($0, selected: selection.selectedTab == $0) }, namespace: nil)
    }

    var body: some View {
        HStack(spacing: 2) {
            if category == .tags {
                segments(TagNamespaceToolbarMenu.displayOrder, selection: $selection.displayMode, compact: compact)
                if let selectedNamespaceGroup = selection.selectedNamespaceGroup, TagNamespaceToolbarMenu.shouldShow(displayMode: selection.displayMode, hasGroups: !selection.namespaceGroups.isEmpty) {
                    Divider().frame(height: 17)
                    namespaceMenu(selected: selectedNamespaceGroup)
                }
            } else {
                segments(category.tabs, selection: $selection.selectedTab, compact: compact)
            }
        }
        .padding(.horizontal, 3)
        .modifier(RegisterToolbarArtwork(item: "category-pages", mark: artwork))
        .modifier(RootToolbarLabelMask())
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("category-pages")
    }

    private func segments<Option: CategoryToolbarOption>(_ options: [Option], selection: Binding<Option>, compact: Bool) -> some View {
        ForEach(options) { option in
            let title = localizer.string(option.titleKey)
            let selected = selection.wrappedValue == option
            Button {
                selection.wrappedValue = option
            } label: {
                segment(option, selected: selected)
            }
            .buttonStyle(SearchToolbarButtonStyle(isSelected: selected, showsHover: true, geometry: compact ? .segment : .textSegment))
            .focusable()
            .focused($focusedSegment, equals: option.rawValue)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .space, .return]) { key in
                if key.key == .space || key.key == .return {
                    selection.wrappedValue = option
                    return .handled
                }
                guard let next = key.key == .leftArrow ? options.first : options.last else { return .ignored }
                selection.wrappedValue = next
                focusedSegment = next.rawValue
                return .handled
            }
            .help(title)
            .accessibilityLabel(title)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("category-page-" + option.rawValue)
        }
    }

    private func namespaceMenu(selected: TagNamespaceGroup) -> some View {
        let title = localizer.string(selected.titleKey)
        return Menu {
            Picker(localizer.string(.tagDisplayGrouped), selection: $selection.selectedNamespaceGroup) {
                ForEach(selection.namespaceGroups) { group in
                    Label(localizer.string(group.titleKey), systemImage: group.toolbarSystemImage).tag(Optional(group))
                }
            }
            .pickerStyle(.inline).labelsHidden().labelStyle(.titleAndIcon)
        } label: {
            ToolbarChoiceMenuLabel(title: title, systemImage: selected.toolbarSystemImage)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(SearchToolbarButtonStyle(showsHover: true, geometry: .menu))
        .tint(.primary)
        .help(title)
        .accessibilityLabel(localizer.string(.tagDisplayGrouped))
        .accessibilityValue(title)
        .accessibilityIdentifier("category-namespace")
    }
}

private protocol CategoryToolbarOption: Identifiable, RawRepresentable, Equatable where RawValue == String {
    var titleKey: L10nKey { get }
    var toolbarSystemImage: String { get }
}

enum TagNamespaceToolbarMenu {
    static let displayOrder: [TagNamespaceDisplayMode] = [.flat, .grouped]

    static func shouldShow(displayMode: TagNamespaceDisplayMode, hasGroups: Bool) -> Bool {
        displayMode == .grouped && hasGroups
    }
}

extension TagCategoryTab: CategoryToolbarOption {
    var toolbarSystemImage: String {
        switch self {
        case .artist: "paintbrush.pointed"
        case .group: "person.3"
        case .parody: "text.below.photo"
        case .character: "person.text.rectangle"
        }
    }
}

extension TagNamespaceDisplayMode: CategoryToolbarOption {
    var toolbarSystemImage: String {
        switch self {
        case .grouped: "list.bullet.below.rectangle"
        case .flat: "list.bullet"
        }
    }
}

extension TagNamespaceGroup {
    var toolbarSystemImage: String {
        switch self {
        case .female: "figure.stand.dress"
        case .male: "figure.stand"
        case .mixed: "figure.2.right.holdinghands"
        case .location: "mappin.and.ellipse"
        case .other: "ellipsis"
        }
    }
}

extension TagSortStrategy {
    var toolbarSystemImage: String {
        switch self {
        case .alphabetical: "textformat.abc"
        case .count: "number"
        case .recentlyAdded: "clock.badge"
        }
    }
}

extension SortDirection {
    var next: Self {
        self == .ascending ? .descending : .ascending
    }
}

enum TagSummarySearch {
    static func filtered(_ tags: [TagDisplaySummary], query: String) -> [TagDisplaySummary] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return tags }
        return tags.filter {
            $0.displayText.localizedStandardContains(term)
                || $0.name.localizedStandardContains(term)
        }
    }
}

enum TagCategorySearchScope: Equatable {
    case tab(TagCategory, TagCategoryTab?)
    case allTags
    case namespace(TagNamespaceGroup?)

    static func resolve(
        category: TagCategory,
        tab: TagCategoryTab?,
        displayMode: TagNamespaceDisplayMode,
        group: TagNamespaceGroup?
    ) -> Self {
        guard category == .tags else { return .tab(category, tab) }
        return displayMode == .grouped ? .namespace(group) : .allTags
    }

    static func query(_ query: String, afterChangingFrom previous: Self, to current: Self) -> String {
        previous == current ? query : ""
    }
}

struct TagCategoryPresentation: Equatable {
    var sections: [TagSummaryGridSection] = []
    var tagCount = 0

    init() {}

    init(tags: [TagDisplaySummary]) {
        sections = tags.isEmpty
            ? []
            : [TagSummaryGridSection(id: "all", titleKey: nil, tags: tags, hasTopSpacing: false)]
        tagCount = tags.count
    }

    init(tags: [TagDisplaySummary], page: Int, pageSize: Int) {
        let pageTags = Pagination.pageItems(tags, page: page, pageSize: pageSize)
        sections = pageTags.isEmpty
            ? []
            : [TagSummaryGridSection(id: "all", titleKey: nil, tags: pageTags, hasTopSpacing: false)]
        tagCount = tags.count
    }

    init(groupedTags: [(group: TagNamespaceGroup, tags: [TagDisplaySummary])]) {
        sections = groupedTags.enumerated().map { offset, element in
            TagSummaryGridSection(
                id: element.group.id,
                titleKey: element.group.titleKey,
                tags: element.tags,
                hasTopSpacing: offset > 0
            )
        }
        tagCount = groupedTags.reduce(0) { $0 + $1.tags.count }
    }

}

struct TagSummaryGridSection: Identifiable, Equatable {
    let id: String
    let titleKey: L10nKey?
    let tags: [TagDisplaySummary]
    let hasTopSpacing: Bool
}

enum TagSummaryCardLayout: Equatable {
    case textOnly
    case landscape
    case characterPortrait

    static func resolve(category: TagCategory, selectedTab: TagCategoryTab) -> Self {
        guard category == .work else { return .textOnly }
        return selectedTab == .character ? .characterPortrait : .landscape
    }

    var hasImage: Bool {
        self != .textOnly
    }

    var aspectRatio: CGFloat {
        self == .characterPortrait ? 2.0 / 3.0 : 3.0 / 2.0
    }

    var columnWidthRange: ClosedRange<CGFloat> {
        switch self {
        case .textOnly: 220...340
        case .landscape: 240...360
        case .characterPortrait: 210...300
        }
    }

    var informationHeight: CGFloat {
        self == .landscape ? 64 : 80
    }

    var nameLineLimit: Int {
        self == .landscape ? 1 : 2
    }
}

enum TagSummaryGridMetrics {
    static let contentPadding: CGFloat = 24
    static let columnSpacing: CGFloat = 20
    static let rowSpacing: CGFloat = 24
    static let cardInformationSpacing: CGFloat = 8
    static let sectionSpacing: CGFloat = 22

    static func columns(for layout: TagSummaryCardLayout) -> [GridItem] {
        [GridItem(
            .adaptive(minimum: layout.columnWidthRange.lowerBound, maximum: layout.columnWidthRange.upperBound),
            spacing: columnSpacing,
            alignment: .top
        )]
    }
}

enum TagSummaryCardHoverMetrics {
    static let hoveredScale: CGFloat = 1.035

    static func scale(isHovering: Bool, reduceMotion: Bool) -> CGFloat {
        isHovering && !reduceMotion ? hoveredScale : 1
    }
}

private enum TagCategoryFloatingMetrics {
    static let horizontalPadding: CGFloat = 20
    static let verticalPadding: CGFloat = 12
    static let contentGap: CGFloat = 6
    static let defaultFooterHeight: CGFloat = 78
}

enum TagCategoryToolbarLayout {
    static let compactDetailWidth: CGFloat = 860

    static func isCompact(detailWidth: CGFloat) -> Bool {
        detailWidth < compactDetailWidth
    }
}

private struct TagCategoryFooterHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct TagSummaryGridSectionHeader: View {
    let section: TagSummaryGridSection
    let localizer: AppLocalizer

    var body: some View {
        if let titleKey = section.titleKey {
            HStack(spacing: 10) {
                Text(localizer.string(titleKey))
                    .font(.title3.weight(.semibold))

                Text(localizer.tagTotalCount(section.tags.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .padding(.top, section.hasTopSpacing ? TagSummaryGridMetrics.sectionSpacing : 0)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct TagSummaryGrid: View {
    let sections: [TagSummaryGridSection]
    let cardLayout: TagSummaryCardLayout
    let localizer: AppLocalizer
    let assetURL: (String) -> URL?
    let onSelectTag: (TagDisplaySummary) -> Void
    let onToggleFollowed: (TagDisplaySummary) -> Void
    let onImportForegroundImage: (Data, TagVisualAssetTarget) -> Void
    let onDropError: (String) -> Void

    var body: some View {
        LazyVGrid(
            columns: TagSummaryGridMetrics.columns(for: cardLayout),
            alignment: .leading,
            spacing: TagSummaryGridMetrics.rowSpacing
        ) {
            ForEach(sections) { section in
                Section {
                    ForEach(section.tags) { tag in
                        TagSummaryCard(
                            tag: tag,
                            layout: cardLayout,
                            localizer: localizer,
                            assetURL: assetURL,
                            onSelect: { onSelectTag(tag) },
                            onToggleFollowed: { onToggleFollowed(tag) },
                            onImportForegroundImage: onImportForegroundImage,
                            onDropError: onDropError
                        )
                        .equatable()
                    }
                } header: {
                    TagSummaryGridSectionHeader(section: section, localizer: localizer)
                }
            }
        }
    }
}

struct CharacterPortraitPlacement: Equatable {
    let scale: Double
    let offsetX: Double
    let offsetY: Double

    init(profile: TagVisualProfile?, expansion: CGFloat = 1) {
        // Retain the automatic head-and-shoulders crop for the collapsed avatar.
        let t = min(1, max(0, Double(expansion)))
        scale = 1 + ((profile?.foregroundScale ?? 1) - 1) * t
        offsetX = (profile?.foregroundOffsetX ?? 0) * t
        offsetY = (profile?.foregroundOffsetY ?? 0) * t
    }

    func offset(in size: CGSize) -> CGSize {
        CGSize(width: offsetX * size.width, height: offsetY * size.height)
    }
}

private struct TagSummaryCard: View, Equatable {
    let tag: TagDisplaySummary
    let layout: TagSummaryCardLayout
    let localizer: AppLocalizer
    let assetURL: (String) -> URL?
    let onSelect: () -> Void
    let onToggleFollowed: () -> Void
    let onImportForegroundImage: (Data, TagVisualAssetTarget) -> Void
    let onDropError: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        Button(action: onSelect) {
            TagSummaryCardFace(tag: tag, layout: layout, localizer: localizer,
                               assetURL: assetURL, isHovering: isHovering)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(tag.displayText), \(localizer.tagItemCount(tag.count))")
        .overlay(alignment: .bottomTrailing) {
            favoriteButton
                .frame(height: layout.informationHeight)
                .padding(.trailing, 13)
        }
        .tagVisualImageDropTarget(
            kind: .foreground,
            localizer: localizer,
            isEnabled: layout.hasImage,
            cornerRadius: 18,
            hasExistingAsset: { tag.visualProfile?.foregroundAssetPath != nil },
            onImport: { imageData in
                onImportForegroundImage(imageData, assetTarget)
            },
            onError: onDropError
        )
        .scaleEffect(TagSummaryCardHoverMetrics.scale(isHovering: isHovering, reduceMotion: reduceMotion))
        .zIndex(isHovering ? 1 : 0)
        .animation(.snappy(duration: 0.16), value: isHovering)
        .contextMenu {
            Button(localizer.string(.view), action: onSelect)
            Button(localizer.string(tag.isFollowed ? .tagUnfollow : .tagFollow), action: onToggleFollowed)
        }
        .onHover { hovering in
            isHovering = hovering
            hovering ? NSCursor.pointingHand.set() : NSCursor.arrow.set()
        }
    }

    private var favoriteButton: some View {
        Button(action: onToggleFollowed) {
            Image(systemName: tag.isFollowed ? "heart.fill" : "heart")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(tag.isFollowed ? .red : .primary)
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(localizer.string(tag.isFollowed ? .tagUnfollow : .tagFollow))
        .help(localizer.string(tag.isFollowed ? .tagUnfollow : .tagFollow))
    }

    private var assetTarget: TagVisualAssetTarget {
        TagVisualAssetTarget(
            tagID: tag.id,
            namespace: tag.namespace,
            name: tag.name,
            rawValue: tag.rawValue
        )
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.tag == rhs.tag && lhs.layout == rhs.layout && lhs.localizer.language == rhs.localizer.language
    }
}

/// Shared by category results and the resource editor, without navigation or import actions.
struct TagSummaryCardFace: View {
    let tag: TagDisplaySummary
    let layout: TagSummaryCardLayout
    let localizer: AppLocalizer
    let assetURL: (String) -> URL?
    var isHovering = false
    var preview: TopicPreviewArtwork?

    var body: some View {
        VStack(spacing: TagSummaryGridMetrics.cardInformationSpacing) {
            if layout.hasImage {
                TagSummaryForegroundImageView(
                    url: tag.visualProfile?.foregroundAssetPath.flatMap(assetURL),
                    profile: tag.visualProfile,
                    layout: layout, preview: preview
                )
                .aspectRatio(layout.aspectRatio, contentMode: .fit)
            }

            informationPanel
        }
    }

    private var informationPanel: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(alignment: .leading, spacing: 5) {
            Text(tag.displayText)
                .font(.headline.weight(.semibold))
                .lineLimit(layout.nameLineLimit)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(localizer.tagItemCount(tag.count))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(.horizontal, 13)
        .padding(.trailing, preview == nil ? 42 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: layout.informationHeight)
        .glassEffect(.regular, in: shape)
        .overlay {
            shape.strokeBorder(.primary.opacity(isHovering ? 0.14 : 0), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }
}

struct TagSummaryForegroundImageView: View {
    let url: URL?
    let profile: TagVisualProfile?
    let layout: TagSummaryCardLayout
    var preview: TopicPreviewArtwork?
    var detailFallback = false

    @State private var image: NSImage?

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let image = (preview == nil ? image : preview?.foreground) {
                    let placement = CharacterPortraitPlacement(profile: profile)
                    let offset = placement.offset(in: proxy.size)
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(placement.scale)
                        .offset(x: offset.width, y: offset.height)
                        .frame(
                            width: proxy.size.width,
                            height: proxy.size.height,
                            alignment: layout == .characterPortrait ? .bottom : .center
                        )
                } else if detailFallback {
                    Image(systemName: layout == .characterPortrait ? "person.crop.circle" : "books.vertical")
                        .font(.system(size: 52, weight: .light))
                        .foregroundStyle(.secondary.opacity(0.48))
                } else {
                    Image(systemName: layout == .characterPortrait ? "person.crop.square" : "photo")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(.secondary.opacity(0.52))
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .clipped()
        .allowsHitTesting(false)
        .task(id: imageIdentity) {
            image = nil
            guard preview == nil, let url else { return }
            let loaded = await TagVisualImageCache.shared.portraitImage(
                for: url,
                version: profile?.updatedAt ?? 0
            )
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }

    private var imageIdentity: String {
        "\(url?.path ?? "none"):\(profile?.updatedAt ?? 0)"
    }
}

private extension View {
    func readTagCategoryFooterHeight() -> some View {
        background {
            GeometryReader { proxy in
                Color.clear
                    .preference(key: TagCategoryFooterHeightPreferenceKey.self, value: proxy.size.height)
            }
        }
    }

}

struct CategoryToolbarSortMenu: View {
    @Binding var sortStrategy: TagSortStrategy
    let localizer: AppLocalizer

    var body: some View {
        let title = localizer.string(.tagSortStrategy)
        let value = localizer.string(sortStrategy.titleKey)
        return Menu {
            Picker(title, selection: $sortStrategy) {
                ForEach(TagSortStrategy.allCases) { strategy in
                    Label(localizer.string(strategy.titleKey), systemImage: strategy.toolbarSystemImage).tag(strategy)
                }
            }
            .pickerStyle(.inline).labelsHidden().labelStyle(.titleAndIcon)
        } label: {
            RootToolbarMark.choice(sortStrategy.toolbarSystemImage, abbreviation: sortStrategy == .alphabetical ? "Ab" : nil)
                .label(title, item: "category-sort")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: "category-sort"))
        .tint(.primary)
        .help(value)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityIdentifier("category-sort")
    }
}
