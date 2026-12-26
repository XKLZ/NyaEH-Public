import Foundation

/// The same groups drive the native toolbar order and the window's glass surfaces.
/// The system search field owns its material, responder and overflow behavior.
enum RootToolbarRegion { case leading, center, trailing, systemSearch }

struct LibraryToolbarSpace: Equatable {
    let wide: Bool
    let separateViews: Bool
    let compactPreview: Bool

    let pathWidth: CGFloat
    static let inspectorThreshold: CGFloat = 820

    init(width: CGFloat, title: Bool = false, fullWindow: Bool = false, searching: Bool = false) {
        // When the app sidebar closes, the traffic lights and sidebar button
        // also occupy the detail column. Keep their space out of the path.
        let available = width - (title ? 82 : 0) - (fullWindow ? 132 : 0)
        wide = available >= 680
        separateViews = available >= 550
        compactPreview = width < Self.inspectorThreshold

        // History + native gaps, sort, more, task and preview. A focused
        // compact search field borrows space from breadcrumbs before actions.
        let fixed: CGFloat = 344 + (separateViews ? 76 : 50)
        let search: CGFloat = wide ? 160 : (searching ? 119 : 36)
        pathWidth = min(480, max(52, (available - fixed - search).rounded(.down)))
    }
}

enum RootToolbarCapsule: Hashable, CaseIterable {
    case shuffle, mode, sorting, layout, favoritesLayout, task, categoryPages, categorySort, management, managementMore, candidates, history, topic, book, nativeSearch

    case fileHistory, filePath, fileSearch, fileView, fileSort, fileMore, filePreview
    case relationSection, relationSearch, relationSort, relationMore, relationPicker
    case resourceNavigation, resourceSection, resourceSearch, resourceView, resourceSort, resourceMore

    var region: RootToolbarRegion {
        switch self {
        case .fileHistory, .filePath, .resourceNavigation, .resourceSection, .relationSection, .relationPicker: .leading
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
    case favorites = "favorites-layout"

    var choices: [SearchResultLayout] {
        self == .favorites ? [.card, .row] : SearchResultLayout.allCases
    }

    var menuID: String { rawValue + "-menu" }
    func buttonID(_ layout: SearchResultLayout) -> String { rawValue + "-" + layout.rawValue }

    func group(expanded: Bool) -> RootToolbarGroup {
        let capsule: RootToolbarCapsule = switch self {
        case .search: .layout
        case .topic: .topic
        case .favorites: .favoritesLayout
        }
        return RootToolbarGroup(capsule, expanded ? choices.map(buttonID) : [menuID])
    }
}

struct RootToolbarLayout: Equatable {
    let groups: [RootToolbarGroup]
    let reservesQuerySpace: Bool

    init(_ page: LibraryDestination, route: LibraryRoute? = nil, coverSearch: Bool = false, expanded: Bool = true, topic: Bool = false, reservesQuerySpace: Bool = false,
         fileSpace: LibraryToolbarSpace = .init(width: 1000), fileSearchOpen: Bool = false,
         resourceSpace: ResourceToolbarSpace = .init(width: 1000), resourceBack: Bool = false, managementListHidden: Bool = false) {
        self.reservesQuerySpace = route == nil && page == .search && reservesQuerySpace
        let task = RootToolbarGroup(.task, ["root-task-center"])
        let settings = RootToolbarGroup(.task, ["root-settings", "root-task-center"])
        if let route {
            switch route {
            case .management(let visit):
                groups = RootToolbarLayout(visit.destination, fileSpace: fileSpace, fileSearchOpen: fileSearchOpen,
                                           resourceSpace: resourceSpace, resourceBack: resourceBack,
                                           managementListHidden: managementListHidden).groups
            case .relationships: groups = resourceSpace.relationshipGroups(back: true) + [task]
            case .bookDetail:
                groups = [.init(.book, ["book-more"]), task]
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
            let list = managementListHidden ? ["management-list"] : []
            groups = [.init(.management, list + ["management-create", "management-update"]),
                      .init(.managementMore, ["management-more"]), task,
                      .init(.candidates, ["management-candidates"])]
        case .fileManagement:
            groups = [
                .init(.fileHistory, ["file-back", "file-forward"]),
                .init(.filePath, ["file-path"]),
                .init(.fileSearch, [fileSpace.wide || fileSearchOpen ? "file-query" : "file-search"]),
                .init(.fileView, fileSpace.separateViews ? ["file-list", "file-grid"] : ["file-view-menu"]),
                .init(.fileSort, ["file-sort", "file-direction"]),
                .init(.fileMore, ["file-more"]), task, .init(.filePreview, ["file-preview"])
            ]
        case .relationshipManagement: groups = resourceSpace.relationshipGroups(back: false) + [task]
        case .resourceManagement:
            groups = resourceSpace.groups(back: resourceBack) + [task]
        case .favoriteManagement:
            groups = [ResultLayoutToolbarScope.favorites.group(expanded: expanded), task]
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
        guard let group = groups.first(where: { $0.items.contains(item) }), group.id.region == .trailing || group.id.region == .leading else { return nil }
        if group.id == .resourceSection || group.id == .relationSection, item.hasSuffix("-text") { return .textSegment }
        if item.hasSuffix("-menu") || item == "category-sort" || item == "file-sort" || item == "relation-order" { return .menu }
        if group.items.count == 1 { return .standalone }
        return item == "root-task-center" ? .trailingTask : .segment
    }

    var items: Set<String> { Set(groups.flatMap(\.items)) }
    func group(for item: String) -> RootToolbarCapsule? { groups.first { $0.items.contains(item) }?.id }
}
