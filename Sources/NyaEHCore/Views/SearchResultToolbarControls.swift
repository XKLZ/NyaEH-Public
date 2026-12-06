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
            ToolbarChoiceMenuLabel(title: localizer.string(.viewSortStrategy), systemImage: store.catalog.advancedSearchSortKey.systemImage)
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
                let active = Color.primary
                let inactive = active.opacity(0.30)
                Image(systemName: "arrow.up.arrow.down")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(ascending ? active : inactive, ascending ? inactive : active)
                    .contentTransition(.interpolate)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: ascending)
            }
        }
        .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: rootItem))
        .help(next)
        .accessibilityLabel(localizer.string(.sortDirection))
        .accessibilityValue(localizer.string(direction.titleKey))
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
        if available >= 820 { self = .wide }
        else if available >= 540 { self = .intermediate }
        else { self = .compact }
    }

    func expandsLayout(coverSearch: Bool) -> Bool {
        self == .wide || (self == .intermediate && coverSearch)
    }
}

struct SearchResultLayoutControl: ToolbarContent {
    let store: SearchStore
    let localizer: AppLocalizer
    var isEnabled = true
    let expanded: Bool

    var body: some ToolbarContent {
        if expanded {
            ForEach(SearchResultLayout.allCases) { layout in
                ToolbarItem(id: "search-layout-" + layout.rawValue, placement: MainWindowToolbarLayout.actionPlacement) {
                    SearchLayoutButton(store: store, layout: layout, localizer: localizer)
                        .disabled(!isEnabled)
                }
                .sharedBackgroundVisibility(.hidden)
            }
        } else {
            ToolbarItem(id: "search-layout-menu", placement: MainWindowToolbarLayout.actionPlacement) {
                SearchLayoutMenu(store: store, localizer: localizer, isEnabled: isEnabled)
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }
}

private struct SearchLayoutButton: View {
    let store: SearchStore
    let layout: SearchResultLayout
    let localizer: AppLocalizer

    var body: some View {
        let selected = store.catalog.advancedSearchResultLayout == layout
        Button {
            store.catalog.advancedSearchResultLayout = layout
        } label: {
            Label(localizer.string(layout.titleKey), systemImage: layout.searchToolbarSymbol)
        }
        .buttonStyle(SearchToolbarButtonStyle(isSelected: selected, showsHover: true, rootItem: "search-layout-" + layout.rawValue))
        .help(localizer.string(layout.titleKey))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("search-layout-" + layout.rawValue)
    }
}

private struct SearchLayoutMenu: View {
    let store: SearchStore
    let localizer: AppLocalizer
    let isEnabled: Bool

    var selection: Binding<SearchResultLayout> {
        Binding(get: { store.catalog.advancedSearchResultLayout }, set: { store.catalog.advancedSearchResultLayout = $0 })
    }

    var picker: some View {
        Picker(localizer.string(.advancedSearchLayout), selection: selection) {
            ForEach(SearchResultLayout.allCases) { layout in
                Label(localizer.string(layout.titleKey), systemImage: layout.searchToolbarSymbol)
                    .tag(layout)
            }
        }
        .pickerStyle(.inline)
        .labelsHidden()
        .labelStyle(.titleAndIcon)
        .buttonStyle(.automatic)
        .disabled(!isEnabled)
    }

    var body: some View {
        let selected = store.catalog.advancedSearchResultLayout
        Menu {
            picker
        } label: {
            ToolbarChoiceMenuLabel(title: localizer.string(.advancedSearchLayout), systemImage: selected.searchToolbarSymbol)
        }
        .menuStyle(.button)
        .buttonStyle(SearchToolbarButtonStyle(showsHover: true, rootItem: "search-layout-menu"))
        .menuIndicator(.hidden)
        .tint(.primary)
        .help(localizer.string(selected.titleKey))
        .accessibilityLabel(localizer.string(.advancedSearchLayout))
        .accessibilityValue(localizer.string(selected.titleKey))
        .accessibilityIdentifier("search-layout-menu")
        .disabled(!isEnabled)
    }
}

/// A menu created while its toolbar item is already clipped does not receive
/// SwiftUI's normal submenu. Give that item the same choices and selection.
@MainActor
struct SearchToolbarOverflowMenus {
    let store: SearchStore
    let localizer: AppLocalizer
    let glass: RootToolbarGlass

    func install(on item: NSToolbarItem) {
        switch item.itemIdentifier.rawValue {
        case "search-layout-menu":
            repair(item, title: .advancedSearchLayout, choices: SearchResultLayout.allCases,
                   selection: SearchLayoutMenu(store: store, localizer: localizer, isEnabled: true).selection,
                   label: \.titleKey, symbol: \.searchToolbarSymbol)
        case "search-sort-menu":
            repair(item, title: .viewSortStrategy, choices: SearchResultSortKey.allCases,
                   selection: SearchResultSortToolbarMenu(store: store, localizer: localizer, isEnabled: true).selection,
                   label: \.titleKey, symbol: \.systemImage)
        default: break
        }
    }

    private func repair<Choice: Equatable>(_ item: NSToolbarItem, title: L10nKey, choices: [Choice],
                                           selection: Binding<Choice>, label: KeyPath<Choice, L10nKey>,
                                           symbol: KeyPath<Choice, String>) {
        let identifier = NSUserInterfaceItemIdentifier("search-overflow-" + item.itemIdentifier.rawValue)
        if item.menuFormRepresentation?.identifier == identifier { return }
        if let submenu = item.menuFormRepresentation?.submenu, !submenu.items.isEmpty { return }
        let title = localizer.string(title)
        let menu = NSMenu(title: title)
        for choice in choices {
            let action = OptionAction(glass: glass, itemID: item.itemIdentifier.rawValue, selected: { selection.wrappedValue == choice },
                                      choose: { selection.wrappedValue = choice })
            let row = NSMenuItem(title: localizer.string(choice[keyPath: label]),
                                 action: #selector(OptionAction.performChoice(_:)), keyEquivalent: "")
            row.image = NSImage(systemSymbolName: choice[keyPath: symbol], accessibilityDescription: nil)
            row.state = action.selected() ? .on : .off
            row.target = action
            // AppKit copies items into the overflow menu. Both copies retain the
            // same action, which reads the current selection and window route.
            row.representedObject = action
            menu.addItem(row)
        }
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        parent.identifier = identifier
        parent.submenu = menu
        item.menuFormRepresentation = parent
    }

    @MainActor
    private final class OptionAction: NSObject, NSMenuItemValidation {
        weak var glass: RootToolbarGlass?
        let itemID: String
        let selected: () -> Bool
        let choose: () -> Void

        init(glass: RootToolbarGlass, itemID: String, selected: @escaping () -> Bool, choose: @escaping () -> Void) {
            self.glass = glass
            self.itemID = itemID
            self.selected = selected
            self.choose = choose
        }

        @objc func performChoice(_ sender: NSMenuItem) {
            if glass?.layout?.group(for: itemID) != nil { choose() }
        }

        func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
            menuItem.state = selected() ? .on : .off
            return glass?.layout?.group(for: itemID) != nil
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
            HStack(spacing: 5) {
                if let abbreviation {
                    Text(verbatim: abbreviation).font(.system(size: 14, weight: .semibold))
                } else {
                    Image(systemName: systemImage)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
            }
            .accessibilityHidden(true)
        }
    }
}

/// The ControlGroup keeps its menu representation; only its expanded chrome is customized.
struct SearchToolbarGlassControlGroupStyle: ControlGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 0) {
            configuration.content
        }
        // Styles belong on the individual triggers. An inherited icon-only button
        // style also reaches menu rows and hides their titles.
        .searchToolbarGlassSurface()
    }
}

extension View {
    func searchToolbarGlassSurface() -> some View {
        fixedSize(horizontal: true, vertical: false)
            .frame(height: 30)
            .padding(3)
            .glassEffect(.regular.interactive(), in: Capsule())
            // The padding is outside the glass, so adjacent items cannot form a continuous capsule.
            .padding(.horizontal, 6)
    }
}

struct SearchToolbarButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var isSelected = false
    var showsHover = false
    var rootItem: String?

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 17))
            .symbolRenderingMode(.monochrome)
            .padding(.horizontal, 6)
            .frame(minWidth: 30, minHeight: 30)
            .foregroundStyle(.primary)
            .modifier(SearchToolbarHighlight(selected: isSelected, pressed: configuration.isPressed, tracksHover: showsHover && isEnabled))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.4)
        if let rootItem {
            label.modifier(RootToolbarLabelMask(item: rootItem))
        } else {
            label
        }
    }
}

struct SearchToolbarHighlight: ViewModifier {
    let selected: Bool
    let pressed: Bool
    let tracksHover: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let opacity = (selected ? 0.13 : 0.0) + (pressed ? 0.12 : (hovering ? 0.08 : 0))
        content
            .background {
                Capsule()
                    .fill(.primary.opacity(opacity))
                    .animation(tracksHover && !reduceMotion ? .easeOut(duration: 0.10) : nil, value: opacity)
            }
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
