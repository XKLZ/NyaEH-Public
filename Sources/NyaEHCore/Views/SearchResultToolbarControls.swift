import AppKit
import SwiftUI

struct SearchResultSortToolbarMenu: View {
    let store: SearchStore
    let localizer: AppLocalizer
    var isEnabled = true

    var selection: Binding<SearchResultSortKey> {
        Binding(get: { store.catalog.advancedSearchSortKey }, set: { store.catalog.advancedSearchSortKey = $0 })
    }

    var picker: some View {
        Picker(localizer.string(.viewSortStrategy), selection: selection) {
            ForEach(SearchResultSortKey.allCases) { key in
                Label(localizer.string(key.titleKey), systemImage: key.systemImage)
                    .tag(key)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        .labelStyle(.titleAndIcon)
        .buttonStyle(.automatic)
        .disabled(!isEnabled)
    }

    var body: some View {
        Menu {
            picker
        } label: {
            RootToolbarMark.choice(store.catalog.advancedSearchSortKey.systemImage).label(localizer.string(.viewSortStrategy), item: "search-sort-menu")
        }
        .menuStyle(.button)
        .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: "search-sort-menu"))
        .menuIndicator(.hidden)
        .tint(.primary)
        .help(localizer.string(store.catalog.advancedSearchSortKey.titleKey))
        .accessibilityLabel(localizer.string(.viewSortStrategy))
        .accessibilityValue(localizer.string(store.catalog.advancedSearchSortKey.titleKey))
        .accessibilityIdentifier("search-sort-menu")
        .disabled(!isEnabled)
    }
}

struct ToolbarSortDirectionButton: View {
    var rootItem = "search-sort-direction"
    @Binding var direction: SortDirection
    let localizer: AppLocalizer

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ascending = direction == .ascending
        let next = localizer.string(ascending ? .sortSwitchToDescending : .sortSwitchToAscending)
        Button {
            direction = direction.next
        } label: {
            Label {
                Text(next)
            } icon: {
                ToolbarSortDirectionSymbol(ascending: ascending)
                    .contentTransition(.interpolate)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: ascending)
            }
        }
        .modifier(RegisterToolbarArtwork(item: rootItem, mark: .direction(ascending: ascending)))
        .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: rootItem))
        .help(next)
        .accessibilityLabel(localizer.string(.sortDirection))
        .accessibilityValue(localizer.string(direction.titleKey))
    }
}

struct ToolbarSortDirectionSymbol: View {
    let ascending: Bool

    var body: some View {
        let active = Color.primary
        let inactive = active.opacity(0.30)
        Image(systemName: "arrow.up.arrow.down")
            .symbolRenderingMode(.palette)
            .foregroundStyle(ascending ? active : inactive, ascending ? inactive : active)
    }
}

struct SearchGroupingToolbarButton: View {
    @Binding var isIndividual: Bool
    let localizer: AppLocalizer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let next = localizer.string(isIndividual ? .searchGroupedResults : .searchIndividualResults)
        Button {
            isIndividual.toggle()
        } label: {
            Label {
                Text(next)
            } icon: {
                Image(systemName: isIndividual ? "document" : "document.on.document")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isIndividual)
            }
        }
        .modifier(RegisterToolbarArtwork(item: "search-grouping", mark: .symbol(isIndividual ? "document" : "document.on.document")))
        .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: "search-grouping"))
        .help(next)
        .accessibilityLabel(localizer.string(.searchGroupingMode))
        .accessibilityValue(localizer.string(isIndividual ? .searchIndividualResults : .searchGroupedResults))
        .accessibilityIdentifier("search-grouping")
    }
}

/// Detail-column breakpoints include the native title, inter-group spaces and sidebar separator.
enum SearchToolbarSpace: Equatable {
    case compact, intermediate, wide

    static let queryReservation: CGFloat = 132

    init(detailWidth: CGFloat, reservesQuerySpace: Bool = false) {
        let available = detailWidth - (reservesQuerySpace ? Self.queryReservation : 0)
        if available >= 854 { self = .wide }
        else if available >= 574 { self = .intermediate }
        else { self = .compact }
    }

    func expandsLayout(coverSearch: Bool) -> Bool {
        self == .wide || (self == .intermediate && coverSearch)
    }
}

struct ResultLayoutToolbarControl: ToolbarContent {
    @Binding var selection: SearchResultLayout
    let scope: ResultLayoutToolbarScope
    let localizer: AppLocalizer
    let backgroundVisibility: Visibility
    let expanded: Bool

    var body: some ToolbarContent {
        if expanded {
            ForEach(scope.choices) { layout in
                ToolbarItem(id: scope.buttonID(layout), placement: MainWindowToolbarLayout.actionPlacement) {
                    ResultLayoutButton(selection: $selection, layout: layout, itemID: scope.buttonID(layout), localizer: localizer)
                }
                .sharedBackgroundVisibility(backgroundVisibility)
            }
        } else {
            ToolbarItem(id: scope.menuID, placement: MainWindowToolbarLayout.actionPlacement) {
                ResultLayoutMenu(selection: $selection, choices: scope.choices, itemID: scope.menuID, localizer: localizer)
            }
            .sharedBackgroundVisibility(backgroundVisibility)
        }
    }
}

private struct ResultLayoutButton: View {
    @Binding var selection: SearchResultLayout
    let layout: SearchResultLayout
    let itemID: String
    let localizer: AppLocalizer

    var body: some View {
        let selected = selection == layout
        Button {
            selection = layout
        } label: {
            RootToolbarMark.symbol(layout.searchToolbarSymbol).label(localizer.string(layout.titleKey), item: itemID, selected: selected)
        }
        .buttonStyle(SearchToolbarButtonStyle(isSelected: selected, showsHover: true, rootItem: itemID))
        .help(localizer.string(layout.titleKey))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(itemID)
    }
}

private struct ResultLayoutMenu: View {
    @Binding var selection: SearchResultLayout
    let choices: [SearchResultLayout]
    let itemID: String
    let localizer: AppLocalizer

    var body: some View {
        Menu {
            Picker(localizer.string(.advancedSearchLayout), selection: $selection) {
                ForEach(choices) { layout in
                    Label(localizer.string(layout.titleKey), systemImage: layout.searchToolbarSymbol)
                        .tag(layout)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .labelStyle(.titleAndIcon)
            .buttonStyle(.automatic)
        } label: {
            RootToolbarMark.choice(selection.searchToolbarSymbol).label(localizer.string(.advancedSearchLayout), item: itemID)
        }
        .menuStyle(.button)
        .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: itemID))
        .menuIndicator(.hidden)
        .tint(.primary)
        .help(localizer.string(selection.titleKey))
        .accessibilityLabel(localizer.string(.advancedSearchLayout))
        .accessibilityValue(localizer.string(selection.titleKey))
        .accessibilityIdentifier(itemID)
    }
}

/// A menu created while its toolbar item is already clipped does not receive
/// SwiftUI's normal submenu. Give that item the same choices and selection.
@MainActor
struct SearchToolbarOverflowMenus {
    let store: SearchStore
    let localizer: AppLocalizer
    let glass: RootToolbarGlass
    let topicVisit: UnifiedTopicVisit?
    var files: LibraryFileStore?
    var preferences: AppPreferences?
    var resources: ResourceManagementStore?
    var relations: RelationshipManagementStore?

    func install(on item: NSToolbarItem) {
        switch item.itemIdentifier.rawValue {
        case "relation-order":
            if let relations {
                repair(item, title: .filesSort, choices: RelationOrder.allCases, selection: Bindable(relations).browse.order,
                       label: \.title, symbol: \.symbol)
            }
        case "relation-filter", "relation-more":
            if let relations { repairRelationships(item, relations) }
        case "resource-more":
            if let resources, let preferences {
                repairResourceActions(item, resources: resources, preferences: preferences)
            }
        case "resource-view-menu":
            if let preferences {
                repair(item, title: .filesView, choices: [false, true], selection: Bindable(preferences).resourceGrid,
                       label: \.resourceViewTitle)
            }
        case "resource-filter":
            if let resources {
                repair(item, title: .resourceUIFilter, choices: ResourceFilter.choices(for: resources.section),
                       selection: Bindable(resources).filter, label: \.uiTitle, variant: resources.section.rawValue)
            }
        case "resource-sort-menu":
            if let resources {
                repair(item, title: .filesSort, choices: ResourceSort.allCases, selection: Bindable(resources).sort,
                       label: \.uiTitle, symbol: \.uiSymbol)
            }
        case "file-sort":
            if let files {
                repair(item, title: .filesSort, choices: LibraryFileStore.Sort.allCases,
                       selection: Bindable(files).sort, label: \.title, symbol: \.symbol)
            }
        case "file-view-menu":
            if let preferences {
                repair(item, title: .filesView, choices: [false, true],
                       selection: Bindable(preferences).libraryFileGrid, label: \.fileViewTitle)
            }
        case "file-more":
            if let files { repairFileActions(item, files: files) }
        case ResultLayoutToolbarScope.search.menuID:
            repair(item, title: .advancedSearchLayout, choices: SearchResultLayout.allCases,
                   selection: Bindable(store.catalog).advancedSearchResultLayout,
                   label: \.titleKey, symbol: \.searchToolbarSymbol)
        case ResultLayoutToolbarScope.favorites.menuID:
            repair(item, title: .advancedSearchLayout, choices: ResultLayoutToolbarScope.favorites.choices,
                   selection: Bindable(store.catalog).favoriteToolbarLayout,
                   label: \.titleKey, symbol: \.searchToolbarSymbol)
        case ResultLayoutToolbarScope.topic.menuID:
            guard let topicVisit else { return }
            repair(item, title: .advancedSearchLayout, choices: SearchResultLayout.allCases,
                   selection: Bindable(topicVisit).layout, label: \.titleKey, symbol: \.searchToolbarSymbol,
                   owner: topicVisit)
        case "search-sort-menu":
            repair(item, title: .viewSortStrategy, choices: SearchResultSortKey.allCases,
                   selection: SearchResultSortToolbarMenu(store: store, localizer: localizer, isEnabled: true).selection,
                   label: \.titleKey, symbol: \.systemImage)
        default: break
        }
    }

    private func repair<Choice: Equatable>(_ item: NSToolbarItem, title: L10nKey, choices: [Choice],
                                           selection: Binding<Choice>, label: KeyPath<Choice, L10nKey>,
                                           symbol: KeyPath<Choice, String>? = nil, owner: UnifiedTopicVisit? = nil,
                                           variant: String = "") {
        let base = "search-overflow-" + item.itemIdentifier.rawValue
        let identifier = NSUserInterfaceItemIdentifier(base + variant)
        if item.menuFormRepresentation?.identifier == identifier {
            if (item.menuFormRepresentation?.representedObject as? UnifiedTopicVisit) === owner { return }
        } else if item.menuFormRepresentation?.identifier?.rawValue.hasPrefix(base) != true,
                  let submenu = item.menuFormRepresentation?.submenu, !submenu.items.isEmpty { return }
        let title = localizer.string(title)
        let menu = NSMenu(title: title)
        for choice in choices {
            let action = OptionAction(glass: glass, itemID: item.itemIdentifier.rawValue, selected: { selection.wrappedValue == choice },
                                      choose: { selection.wrappedValue = choice })
            let row = NSMenuItem(title: localizer.string(choice[keyPath: label]),
                                 action: #selector(OptionAction.performChoice(_:)), keyEquivalent: "")
            if let symbol { row.image = NSImage(systemSymbolName: choice[keyPath: symbol], accessibilityDescription: nil) }
            row.state = action.selected() ? .on : .off
            row.target = action
            // AppKit copies items into the overflow menu. Both copies retain the
            // same action, which reads the current selection and window route.
            row.representedObject = action
            menu.addItem(row)
        }
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.identifier = identifier
        parent.representedObject = owner
        parent.submenu = menu
        item.menuFormRepresentation = parent
    }

    private func repairRelationships(_ item: NSToolbarItem, _ store: RelationshipManagementStore) {
        guard item.menuFormRepresentation?.submenu?.items.isEmpty != false else { return }
        let id = item.itemIdentifier.rawValue
        let filter = id == "relation-filter"
        let menu = NSMenu(title: localizer.string(filter ? .relFilter : .managementMoreActions))
        func add(_ key: L10nKey, selected: @escaping () -> Bool = { false },
                 enabled: @escaping () -> Bool = { true }, perform: @escaping () -> Void) {
            let action = OptionAction(glass: glass, itemID: id, selected: selected, choose: perform)
            action.enabled = { !store.saving && enabled() }
            let row = NSMenuItem(title: localizer.string(key), action: #selector(OptionAction.performChoice(_:)), keyEquivalent: "")
            row.target = action
            row.representedObject = action
            menu.addItem(row)
        }
        if filter {
            for scope in RelationScope.allCases {
                add(scope.title, selected: { store.browse.scope == scope && store.browse.source == nil }) {
                    store.scope(scope)
                }
            }
            menu.addItem(.separator())
            for source in RelationSource.allCases {
                add(source.title, selected: { store.browse.source == source }) { store.filterSource(source) }
            }
        } else {
            add(.relReview, enabled: { !store.reviewing }) { store.startReview() }
            add(.relFinish, enabled: { store.reviewing }) { store.finishReview() }
            add(.relAdd, enabled: { store.subject != nil }) { store.adding = true }
            add(.relUndo, enabled: { store.canUndo }) { store.undo() }
            add(.relRedo, enabled: { store.canRedo }) { store.redo() }
            add(.resourceUIReset) { store.resetFilters() }
        }
        let parent = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        parent.submenu = menu
        item.menuFormRepresentation = parent
    }

    private func repairResourceActions(_ item: NSToolbarItem, resources: ResourceManagementStore, preferences: AppPreferences) {
        guard item.menuFormRepresentation?.submenu?.items.isEmpty != false else { return }
        let title = localizer.string(.managementMoreActions)
        let menu = NSMenu(title: title)
        for action in ResourceMoreAction.allCases {
            let choice = OptionAction(glass: glass, itemID: "resource-more", selected: { false }) {
                action.perform(in: resources, preferences: preferences)
            }
            choice.enabled = { action.enabled(in: resources) }
            let row = NSMenuItem(title: localizer.string(action.title), action: #selector(OptionAction.performChoice(_:)), keyEquivalent: "")
            row.image = NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil)
            row.target = choice
            row.representedObject = choice
            menu.addItem(row)
        }
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.submenu = menu
        item.menuFormRepresentation = parent
    }

    private func repairFileActions(_ item: NSToolbarItem, files: LibraryFileStore) {
        guard item.menuFormRepresentation?.submenu?.items.isEmpty != false else { return }
        let title = localizer.string(.managementMoreActions)
        let menu = NSMenu(title: title)
        func add(_ key: L10nKey, to parent: NSMenu? = nil, enabled: @escaping () -> Bool = { true },
                 selected: @escaping () -> Bool = { false }, action: @escaping () -> Void) {
            let choice = OptionAction(glass: glass, itemID: "file-more", selected: selected, choose: action)
            choice.enabled = enabled
            let row = NSMenuItem(title: localizer.string(key), action: #selector(OptionAction.performChoice(_:)), keyEquivalent: "")
            row.target = choice
            row.representedObject = choice
            (parent ?? menu).addItem(row)
        }
        add(.filesNew, enabled: { files.canEdit }) { files.editRequest = UUID() }
        add(.filesCopyIn, enabled: { files.canEdit }) { files.copyRequest = UUID() }
        menu.addItem(.separator())
        let filter = NSMenuItem(title: localizer.string(.type), action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: filter.title)
        for kind in LibraryFileStore.Filter.allCases {
            add(kind.title, to: submenu, selected: { files.filter == kind }) { files.filter = kind }
        }
        filter.submenu = submenu
        menu.addItem(filter)
        menu.addItem(.separator())
        add(.filesRecursive, selected: { files.recursive }) { files.recursive.toggle() }
        add(.filesHidden, selected: { files.hidden }) { files.hidden.toggle() }
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.submenu = menu
        item.menuFormRepresentation = parent
    }

    @MainActor
    private final class OptionAction: NSObject, NSMenuItemValidation {
        weak var glass: RootToolbarGlass?
        let itemID: String
        let selected: () -> Bool
        let choose: () -> Void
        var enabled: () -> Bool = { true }

        init(glass: RootToolbarGlass, itemID: String, selected: @escaping () -> Bool, choose: @escaping () -> Void) {
            self.glass = glass
            self.itemID = itemID
            self.selected = selected
            self.choose = choose
        }

        @objc func performChoice(_ sender: NSMenuItem) {
            if enabled(), glass?.layout?.group(for: itemID) != nil { choose() }
        }

        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
            menuItem.state = selected() ? .on : .off
            return enabled() && glass?.layout?.group(for: itemID) != nil
        }
    }


}

struct ToolbarChoiceMenuLabel: View {
    let title: String
    let systemImage: String
    var abbreviation: String? = nil

    var body: some View {
        Label {
            Text(title)
        } icon: {
            RootToolbarMark.choice(systemImage, abbreviation: abbreviation)
            .accessibilityHidden(true)
        }
    }
}

struct SearchToolbarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.rootToolbarGlass) private var glass
    var isSelected = false
    var showsHover = false
    var rootItem: String?
    var geometry: ToolbarButtonGeometry?

    func makeBody(configuration: Configuration) -> some View {
        let pointerDown = rootItem.map { glass?.pressedItem == $0 } ?? false
        let label = configuration.label
            .modifier(ToolbarButtonFace(geometry: geometry ?? rootItem.flatMap { glass?.layout?.geometry(for: $0) }, selected: isSelected,
                                        pressed: configuration.isPressed || pointerDown, tracksHover: showsHover && isEnabled))
            .opacity(isEnabled ? 1 : 0.4)
        if rootItem != nil {
            label.modifier(RootToolbarLabelMask())
        } else {
            label
        }
    }
}

/// Keep the hit target and symbol independent of the painted selection/rollover.
/// A wide SF Symbol must never make its toolbar item wider than its neighbour.
enum ToolbarButtonGeometry {
    case standalone, segment, menu, trailingTask, textSegment

    var slotWidth: CGFloat {
        switch self {
        case .standalone, .trailingTask: 36
        case .segment: 38
        case .textSegment: 94
        case .menu: 50
        }
    }
    var faceWidth: CGFloat {
        switch self {
        case .standalone: 30
        case .segment, .trailingTask: 34
        case .menu, .textSegment: slotWidth - 4
        }
    }
    var faceHeight: CGFloat { self == .standalone ? 30 : 28 }
}

struct ToolbarButtonFace: ViewModifier {
    let geometry: ToolbarButtonGeometry?
    var selected = false
    var pressed = false
    var tracksHover = false
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let ordinary = (selected ? 0.13 : 0.0) + (hovering ? 0.08 : 0)
        let down = geometry == nil ? (selected ? 0.25 : 0.12) : (selected ? 0.34 : 0.28)
        let opacity = pressed ? down : ordinary
        content
            .labelStyle(.iconOnly)
            .font(.system(size: 17))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.primary)
            .padding(.horizontal, geometry == nil ? 6 : 0)
            .frame(minWidth: geometry == .textSegment ? 90 : 30, minHeight: geometry == nil ? 30 : nil)
            .frame(width: geometry == .textSegment ? nil : geometry?.faceWidth, height: geometry?.faceHeight)
            .background {
                Capsule()
                    .fill(.primary.opacity(opacity))
                    .animation(tracksHover && !pressed && !reduceMotion ? .easeOut(duration: 0.10) : nil, value: opacity)
            }
            .padding(.horizontal, geometry == .textSegment ? 2 : 0)
            .frame(width: geometry == .textSegment ? nil : geometry?.slotWidth, height: geometry == nil ? nil : 36)
            .contentShape(RoundedRectangle(cornerRadius: geometry == nil ? 15 : 0))
            .background { if tracksHover { SearchToolbarHoverSurface(hovering: $hovering) } }
    }
}

/// Each native toolbar item hosts a separate SwiftUI root. Track rollover on that
/// item's bounds while leaving mouse clicks and keyboard focus with its button.
private struct SearchToolbarHoverSurface: NSViewRepresentable {
    @Binding var hovering: Bool

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: view, userInfo: nil))
        return view
    }
    func updateNSView(_ view: Surface, context: Context) {
        view.onHover = { hovering = $0 }
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Surface, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    final class Surface: NSView {
        var onHover: ((Bool) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { onHover?(true) }
        override func mouseExited(with event: NSEvent) { onHover?(false) }
    }
}

private extension Bool {
    var fileViewTitle: L10nKey { self ? .filesGrid : .filesList }
    var resourceViewTitle: L10nKey { self ? .resourceUIGrid : .filesList }
}
