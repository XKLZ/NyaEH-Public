import SwiftUI

/// The resource browser has independent search and list focus in every window.
@MainActor @Observable final class ResourceBrowserState {
    var searchExpanded = false
    var focusRequest: UUID?
    var listOpen = false
    var listFocusRequest: UUID?
    @ObservationIgnored var leadingIDs: [ResourceSection: Tag.DatabaseID] = [:]

    func requestSearch(compact: Bool) {
        if compact { listOpen = true }
        searchExpanded = true
        focusRequest = UUID()
    }

    func deactivate() {
        searchExpanded = false
        focusRequest = nil
        listOpen = false
    }
}

struct ResourceToolbarSpace: Equatable {
    let compact: Bool
    let width: CGFloat
    let searching: Bool

    init(width: CGFloat, title: Bool = false, fullWindow: Bool = false, searching: Bool = false) {
        compact = width < ResourcePaneLayout.threshold
        self.width = width - (title ? 82 : 0) - (fullWindow ? 132 : 0)
        self.searching = searching
    }

    func groups(back: Bool) -> [RootToolbarGroup] {
        // The standalone More button keeps its own 36-point face and native inter-group gap.
        let available = width - (back ? 42 : 0) - (compact ? 48 : 0) - 48
        var groups = [RootToolbarGroup]()
        let navigation = (back ? ["resource-back"] : []) + (compact ? ["resource-picker"] : [])
        if !navigation.isEmpty { groups.append(.init(.resourceNavigation, navigation)) }
        let label = available >= 728 ? "-text" : ""
        groups.append(.init(.resourceSection, ["resource-works" + label, "resource-characters" + label]))
        groups.append(.init(.resourceSearch, [available >= 604 || searching ? "resource-query" : "resource-search"]))
        groups.append(.init(.resourceView, available >= 490 ? ["resource-list", "resource-grid"] : ["resource-view-menu"]))
        groups.append(.init(.resourceSort, ["resource-filter", "resource-sort-menu", "resource-direction"]))
        groups.append(.init(.resourceMore, ["resource-more"]))
        return groups
    }
}

enum ResourceMoreAction: CaseIterable {
    case recheck, resetLayout

    var title: L10nKey { self == .recheck ? .resourceUIRecheck : .resourceUIResetLayout }
    var symbol: String { self == .recheck ? "arrow.clockwise" : "rectangle.split.2x1" }

    @MainActor func enabled(in store: ResourceManagementStore) -> Bool {
        self == .resetLayout || (!store.busyEditing && !store.isLoading && !store.isChecking)
    }

    @MainActor func perform(in store: ResourceManagementStore, preferences: AppPreferences) {
        guard enabled(in: store) else { return }
        switch self {
        case .recheck:
            store.recheckImages()
        case .resetLayout:
            preferences.resourceGrid = false
            preferences.resourceListWidth = ResourcePaneLayout.defaultListWidth
            store.sort = .count
            store.ascending = false
        }
    }
}

extension ResourceFilter {
    var uiTitle: L10nKey {
        switch self {
        case .all: .resourceUIAll
        case .complete: .resourceUIComplete
        case .customized: .resourceUICustomized
        case .missingLogo: .resourceUIMissingLogo
        case .missingBackground: .resourceUIMissingBackground
        case .missingPortrait: .resourceUIMissingPortrait
        case .missingIntro: .resourceUIMissingIntro
        case .noCustomIntro: .resourceUINoCustomIntro
        case .broken: .resourceUIBroken
        }
    }

    static func choices(for section: ResourceSection) -> [Self] {
        let artwork: [Self] = section == .works ? [.missingLogo, .missingBackground] : [.missingPortrait]
        return [.all, .complete, .customized] + artwork + [.missingIntro, .noCustomIntro, .broken]
    }
}

extension ResourceSort {
    var uiTitle: L10nKey {
        switch self {
        case .name: .filesName
        case .count: .resourceUIBookCount
        case .completeness: .resourceUICompleteness
        case .modified: .filesModified
        }
    }

    var uiSymbol: String {
        switch self {
        case .name: "character.text.justify"
        case .count: "books.vertical"
        case .completeness: "chart.pie"
        case .modified: "clock.badge"
        }
    }
}

struct ResourceLeadingToolbar<Actions: ToolbarContent>: ToolbarContent {
    let layout: RootToolbarLayout
    let background: Visibility
    @ToolbarContentBuilder let actions: (RootToolbarGroup, Visibility) -> Actions

    var body: some ToolbarContent {
        // Give AppKit distinct configurations, as for the trailing groups. A reused
        // ForEach can keep the transition's hidden background after the overlay leaves.
        if background == .visible {
            groups(background: .visible)
        } else {
            groups(background: .hidden)
        }
    }

    @ToolbarContentBuilder
    private func groups(background: Visibility) -> some ToolbarContent {
        ForEach(layout.groups.filter { $0.id.region == .leading }, id: \.self) { group in
            actions(group, background)
            ToolbarSpacer(.fixed, placement: MainWindowToolbarLayout.actionPlacement)
        }
    }
}

struct ResourceToolbar: ToolbarContent {
    let group: RootToolbarGroup
    let store: ResourceManagementStore
    let browser: ResourceBrowserState
    let preferences: AppPreferences
    let background: Visibility

    var body: some ToolbarContent {
        ForEach(group.items, id: \.self) { item in
            ToolbarItem(id: item, placement: MainWindowToolbarLayout.actionPlacement) {
                ResourceToolbarControl(id: item, store: store, browser: browser, preferences: preferences)
                    .accessibilityIdentifier(item)
            }
            .sharedBackgroundVisibility(background)
        }
    }
}

private struct ResourceToolbarControl: View {
    let id: String
    @Bindable var store: ResourceManagementStore
    @Bindable var browser: ResourceBrowserState
    @Bindable var preferences: AppPreferences
    private var l: AppLocalizer { preferences.localizer }

    @ViewBuilder var body: some View {
        switch id {
        case "resource-back":
            button(.back, "chevron.left") {
                browser.listOpen = false
                store.goBack()
            }.disabled(store.busyEditing)
        case "resource-picker":
            button(.resourceUIPicker, "photo.on.rectangle.angled", selected: browser.listOpen) {
                browser.listOpen.toggle()
                if browser.listOpen { browser.listFocusRequest = UUID() }
            }
        case "resource-works", "resource-works-text": section(.works, .tagCategoryWork, TagCategoryTab.parody.toolbarSystemImage)
        case "resource-characters", "resource-characters-text": section(.characters, .tagCategoryCharacter, TagCategoryTab.character.toolbarSystemImage)
        case "resource-search":
            button(.resourceUISearch, "magnifyingglass", selected: !store.query.isEmpty) {
                browser.requestSearch(compact: availableAsOverlay)
            }
        case "resource-query":
            NativeToolbarSearchField(text: $store.query, placeholder: l.string(.resourceUISearch), item: id,
                                     expanded: $browser.searchExpanded, focusRequest: $browser.focusRequest) {
                if store.isOutsideFilter, !store.busyEditing, let first = store.rows.first {
                    store.select(first.id)
                }
                browser.listFocusRequest = UUID()
            }
            .frame(width: availableAsOverlay ? 118 : 164, height: 36)
            .modifier(RootToolbarLabelMask())
            .modifier(RegisterToolbarArtwork(item: id, mark: .symbol("magnifyingglass")))
        case "resource-list", "resource-grid":
            let grid = id == "resource-grid"
            button(grid ? .resourceUIGrid : .filesList, grid ? "square.grid.2x2" : "list.bullet",
                   selected: grid == preferences.resourceGrid) { preferences.resourceGrid = grid }
        case "resource-view-menu":
            menu(.filesView, .choice(preferences.resourceGrid ? "square.grid.2x2" : "list.bullet"),
                 value: preferences.resourceGrid ? .resourceUIGrid : .filesList) {
                Picker(l.string(.filesView), selection: $preferences.resourceGrid) {
                    Label(l.string(.filesList), systemImage: "list.bullet").tag(false)
                    Label(l.string(.resourceUIGrid), systemImage: "square.grid.2x2").tag(true)
                }
            }
        case "resource-filter":
            let filtered = store.filter != .all
            menu(.resourceUIFilter, .symbol(filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"),
                 value: store.filter.uiTitle, selected: filtered) {
                Picker(l.string(.resourceUIFilter), selection: Binding(get: { store.filter }, set: { filter in
                    store.filter = filter
                    if availableAsOverlay { browser.listOpen = true }
                })) {
                    ForEach(ResourceFilter.choices(for: store.section), id: \.self) { filter in
                        Text(l.string(filter.uiTitle)).tag(filter)
                    }
                }
            }
        case "resource-sort-menu":
            menu(.filesSort, .choice(store.sort.uiSymbol), value: store.sort.uiTitle) {
                Picker(l.string(.filesSort), selection: $store.sort) {
                    ForEach(ResourceSort.allCases, id: \.self) { sort in
                        Label(l.string(sort.uiTitle), systemImage: sort.uiSymbol).tag(sort)
                    }
                }
            }
        case "resource-direction":
            ToolbarSortDirectionButton(rootItem: id, direction: Binding(
                get: { store.ascending ? .ascending : .descending },
                set: { store.ascending = $0 == .ascending }), localizer: l)
        case "resource-more":
            menu(.managementMoreActions, .symbol("ellipsis"), value: .managementMoreActions) {
                ForEach(ResourceMoreAction.allCases, id: \.self) { action in
                    Button(l.string(action.title), systemImage: action.symbol) {
                        action.perform(in: store, preferences: preferences)
                    }.disabled(!action.enabled(in: store))
                }
            }
        default: EmptyView()
        }
    }

    @Environment(\.rootToolbarGlass) private var glass
    private var availableAsOverlay: Bool { glass?.layout?.items.contains("resource-picker") == true }

    private func section(_ section: ResourceSection, _ key: L10nKey, _ symbol: String) -> some View {
        let selected = store.section == section
        let title = l.string(key)
        let segment = CategoryToolbarSegment(symbol: symbol, title: id.hasSuffix("-text") ? title : nil, selected: selected)
        return Button {
            if !selected { store.selectSection(section) }
            if availableAsOverlay { browser.listOpen = true }
        } label: {
            segment.modifier(RegisterToolbarArtwork(item: id, mark: .segment(segment), selected: selected))
        }
        .buttonStyle(SearchToolbarButtonStyle(isSelected: selected, showsHover: true, rootItem: id, geometry: segment.geometry))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel(title)
        .help(title)
        .disabled(store.busyEditing)
    }

    private func button(_ key: L10nKey, _ symbol: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { RootToolbarMark.symbol(symbol).label(l.string(key), item: id, selected: selected) }
            .buttonStyle(SearchToolbarButtonStyle(isSelected: selected, showsHover: true, rootItem: id))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help(l.string(key))
    }

    private func menu<Items: View>(_ title: L10nKey, _ mark: RootToolbarMark, value: L10nKey, selected: Bool = false,
                                   @ViewBuilder content: () -> Items) -> some View {
        Menu {
            content().pickerStyle(.inline).labelsHidden().buttonStyle(.automatic).labelStyle(.titleAndIcon)
        } label: {
            mark.label(l.string(title), item: id, selected: selected)
        }
        .menuStyle(.button)
        .buttonStyle(SearchToolbarButtonStyle(isSelected: selected, showsHover: true, rootItem: id))
        .menuIndicator(.hidden).tint(.primary).help(l.string(value))
        .accessibilityLabel(l.string(title))
        .accessibilityValue(l.string(value))
    }
}
