import Foundation

/// The same groups drive the native toolbar order and the window's glass surfaces.
/// The system search field owns its material, responder and overflow behavior.
enum RootToolbarRegion { case center, trailing, systemSearch }

enum RootToolbarCapsule: Hashable, CaseIterable {
    case shuffle, mode, sorting, layout, task, categoryPages, categorySort, management, candidates, history, topic, book, nativeSearch

    var region: RootToolbarRegion {
        switch self {
        case .categoryPages: .center
        case .nativeSearch: .systemSearch
        default: .trailing
        }
    }
}

struct RootToolbarGroup: Identifiable, Hashable {
    let id: RootToolbarCapsule
    let items: [String]

    init(_ id: RootToolbarCapsule, _ items: [String]) {
        self.id = id
        self.items = items
    }
}

enum ResultLayoutToolbarScope: String {
    case search = "search-layout"
    case topic = "topic-layout"

    var menuID: String { rawValue + "-menu" }
    func buttonID(_ layout: SearchResultLayout) -> String { rawValue + "-" + layout.rawValue }

    func group(expanded: Bool) -> RootToolbarGroup {
        RootToolbarGroup(self == .search ? .layout : .topic,
                         expanded ? SearchResultLayout.allCases.map(buttonID) : [menuID])
    }
}

struct RootToolbarLayout: Equatable {
    let groups: [RootToolbarGroup]
    let reservesQuerySpace: Bool

    init(_ page: LibraryDestination, route: LibraryRoute? = nil, coverSearch: Bool = false, expanded: Bool = true, topic: Bool = false, reservesQuerySpace: Bool = false) {
        self.reservesQuerySpace = route == nil && page == .search && reservesQuerySpace
        let task = RootToolbarGroup(.task, ["root-task-center"])
        let settings = RootToolbarGroup(.task, ["root-settings", "root-task-center"])
        if let route {
            switch route {
            case .bookDetail:
                groups = [.init(.book, ["book-edit-metadata", "book-fetch-metadata", "book-rescan-cover"]), task]
            case .workDetail, .characterDetail, .creatorDetail:
                groups = [ResultLayoutToolbarScope.topic.group(expanded: expanded), settings]
            case .collectionDetail:
                groups = [settings]
            }
            return
        }
        switch page {
        case .home:
            groups = [.init(.shuffle, ["home-shuffle"]), task]
        case .search:
            let mode = RootToolbarGroup(.mode, ["search-mode-broad", "search-mode-exact"])
            let sort = coverSearch ? ["search-grouping"] : ["search-sort-menu", "search-sort-direction", "search-grouping"]
            groups = (coverSearch ? [] : [mode]) + [.init(.sorting, sort),
                ResultLayoutToolbarScope.search.group(expanded: expanded),
                .init(.task, ["search-help", "root-task-center"])]
        case .tagCategory:
            groups = [.init(.categoryPages, ["category-pages"]), .init(.categorySort, ["category-sort", "category-direction"]),
                      task, .init(.nativeSearch, [])]
        case .collectionManagement, .versionManagement:
            groups = [.init(.management, ["management-create", "management-update"]), task,
                      .init(.candidates, ["management-candidates"])]
        case .favoriteManagement:
            groups = [task]
        case .importLibrary:
            groups = [.init(.history, ["import-history"]), settings]
        case .developmentTools:
            groups = (topic ? [ResultLayoutToolbarScope.topic.group(expanded: expanded)] : []) + [settings]
        case .library, .collection:
            groups = [settings]
        }
    }

    var trailing: [RootToolbarGroup] { groups.filter { $0.id.region == .trailing } }
    /// Only a task slot at the window edge can stay pinned across two native layouts.
    var endsWithTask: Bool { groups.last?.items.last == "root-task-center" }

    func geometry(for item: String) -> ToolbarButtonGeometry? {
        guard let group = groups.first(where: { $0.items.contains(item) }), group.id.region == .trailing else { return nil }
        if item.hasSuffix("-menu") || item == "category-sort" { return .menu }
        if group.items.count == 1 { return .standalone }
        return item == "root-task-center" ? .trailingTask : .segment
    }

    var items: Set<String> { Set(groups.flatMap(\.items)) }
    func group(for item: String) -> RootToolbarCapsule? { groups.first { $0.items.contains(item) }?.id }
}
