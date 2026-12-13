import SwiftUI

struct RelationshipNavigation {
    let open: @MainActor (TagDisplaySummary, Int64?, Int64?) -> Void
}
extension EnvironmentValues {
    @Entry var relationNavigation: RelationshipNavigation?
}

extension ResourceToolbarSpace {
    func relationshipGroups(back: Bool) -> [RootToolbarGroup] {
        let available = width - (back ? 48 : 0) - (compact ? 48 : 0)
        let label = available >= 790 ? "-text" : ""
        var groups = [RootToolbarGroup]()
        if compact { groups.append(.init(.relationPicker, ["relation-picker"])) }
        groups.append(.init(.relationSection, ["relation-creators" + label, "relation-works" + label]))
        groups.append(.init(.relationSearch, [available >= 570 || searching ? "relation-query" : "relation-search"]))
        groups.append(.init(.relationSort, ["relation-filter", "relation-order", "relation-direction"]))
        groups.append(.init(.relationMore, ["relation-more"]))
        return groups
    }
}

struct RelationshipToolbar: ToolbarContent {
    let group: RootToolbarGroup
    let store: RelationshipManagementStore
    let background: Visibility
    let l: AppLocalizer

    var body: some ToolbarContent {
        ForEach(group.items, id: \.self) { id in
            ToolbarItem(id: id, placement: MainWindowToolbarLayout.actionPlacement) {
                RelationToolbarControl(id: id, store: store, browser: store.browser, l: l)
                    .accessibilityIdentifier(id)
            }
            .sharedBackgroundVisibility(background)
        }
    }
}

private enum RelationFilterChoice: Hashable {
    case scope(RelationScope)
    case source(RelationSource)
}

private struct RelationToolbarControl: View {
    let id: String
    @Bindable var store: RelationshipManagementStore
    @Bindable var browser: ResourceBrowserState
    let l: AppLocalizer
    @Environment(\.rootToolbarGlass) private var glass
    private var compact: Bool { glass?.layout?.items.contains("relation-picker") == true }

    @ViewBuilder var body: some View {
        switch id {
        case "relation-picker":
            button(.relPick, "sidebar.left", selected: browser.listOpen) { browser.listOpen.toggle() }
        case "relation-creators", "relation-creators-text", "relation-works", "relation-works-text":
            let space: RelationSpace = id.hasPrefix("relation-works") ? .works : .creators
            let selected = store.direction.space == space
            let title = l.string(space == .creators ? .relCreation : .tagCategoryWork)
            let category: TagCategoryTab = space == .creators ? .artist : .parody
            let segment = CategoryToolbarSegment(symbol: category.toolbarSystemImage,
                                                 title: id.hasSuffix("-text") ? title : nil, selected: selected)
            Button {
                if !selected { store.selectDirection(.init(space: space)) }
                if compact { browser.listOpen = true }
            } label: {
                segment.modifier(RegisterToolbarArtwork(item: id, mark: .segment(segment), selected: selected))
            }
            .buttonStyle(SearchToolbarButtonStyle(isSelected: selected, showsHover: true, rootItem: id, geometry: segment.geometry))
            .accessibilityAddTraits(selected ? .isSelected : []).accessibilityLabel(title).help(l.string(space.title))
            .disabled(store.saving)
        case "relation-search":
            button(.relSearch, "magnifyingglass", selected: !store.query.isEmpty) { browser.requestSearch(compact: compact) }
        case "relation-query":
            NativeToolbarSearchField(text: $store.query, placeholder: l.string(.relSearch), item: id,
                                     expanded: $browser.searchExpanded, focusRequest: $browser.focusRequest) {
                store.submitSearch()
            }
            .frame(width: compact ? 118 : 164, height: 36)
            .modifier(RootToolbarLabelMask())
            .modifier(RegisterToolbarArtwork(item: id, mark: .symbol("magnifyingglass")))
        case "relation-filter":
            let active = store.browse.source != nil || store.browse.scope != .all
            menu(.relFilter, .symbol(active ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"),
                 value: store.browse.source?.title ?? store.browse.scope.title, selected: active) {
                Picker(l.string(.relFilter), selection: Binding(get: {
                    store.browse.source.map(RelationFilterChoice.source) ?? .scope(store.browse.scope)
                }, set: { choice in
                    switch choice {
                    case .scope(let scope): store.scope(scope)
                    case .source(let source): store.filterSource(source)
                    }
                    if compact { browser.listOpen = true }
                })) {
                    ForEach(RelationScope.allCases, id: \.self) { scope in
                        Text(l.string(scope.title)).tag(RelationFilterChoice.scope(scope))
                    }
                    Divider()
                    ForEach(RelationSource.allCases, id: \.self) { source in
                        Text(l.string(source.title)).tag(RelationFilterChoice.source(source))
                    }
                }
            }
        case "relation-order":
            menu(.filesSort, .choice(store.browse.order.symbol), value: store.browse.order.title) {
                Picker(l.string(.filesSort), selection: $store.browse.order) {
                    ForEach(RelationOrder.allCases, id: \.self) { order in
                        Label(l.string(order.title), systemImage: order.symbol).tag(order)
                    }
                }
            }
        case "relation-direction":
            ToolbarSortDirectionButton(rootItem: id, direction: Binding(get: {
                store.browse.ascending ? .ascending : .descending
            }, set: { store.browse.ascending = $0 == .ascending }), localizer: l)
        case "relation-more":
            menu(.managementMoreActions, .symbol("ellipsis"), value: .managementMoreActions) {
                Button(l.string(store.reviewing ? .relFinish : .relReview), systemImage: "checklist") {
                    if store.reviewing { store.finishReview() } else { store.startReview() }
                }.disabled(store.saving || store.loading)
                Button(l.string(.relAdd), systemImage: "plus") { store.adding = true }.disabled(store.subject == nil || store.saving)
                Divider()
                Button(l.string(.relUndo), systemImage: "arrow.uturn.backward", action: store.undo).disabled(!store.canUndo)
                Button(l.string(.relRedo), systemImage: "arrow.uturn.forward", action: store.redo).disabled(!store.canRedo)
                Divider()
                Button(l.string(.resourceUIReset), action: store.resetFilters)
            }
        default: EmptyView()
        }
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

struct RelationTopicLinks: View {
    let subject: TagDisplaySummary
    let extra: [TagDisplaySummary]
    let localizer: AppLocalizer
    let open: (TagDisplaySummary) -> Void
    var showsManage = true
    @Environment(\.relationNavigation) private var navigation

    var body: some View {
        if let navigation, showsManage || !extra.isEmpty {
            HStack {
                if !extra.isEmpty {
                    Text(localizer.string(.relNoBooks)).font(.caption).foregroundStyle(.secondary)
                    ScrollView(.horizontal) {
                        LazyHStack {
                            ForEach(extra) { tag in
                                Button(tag.displayText) { open(tag) }.buttonStyle(.glass).help(tag.rawValue)
                            }
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                }
                if showsManage {
                    Spacer(minLength: 0)
                    Button {
                        navigation.open(subject, nil, nil)
                    } label: {
                        Label(localizer.string(.relManage), systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    .buttonStyle(.glass).controlSize(.small)
                    .accessibilityIdentifier("relationships.open.\(subject.id)")
                }
            }.padding(.vertical, 4)
        }
    }
}
