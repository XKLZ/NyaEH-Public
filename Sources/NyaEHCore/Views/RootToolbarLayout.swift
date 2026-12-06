import Foundation

/// The same groups drive the native toolbar order and the window's glass surfaces.
/// The system search field owns its material, responder and overflow behavior.
enum RootToolbarRegion { case center, trailing, systemSearch }

enum RootToolbarCapsule: Hashable, CaseIterable {
    case shuffle, mode, sorting, layout, task, categoryPages, categorySort, management, candidates, history, topic, nativeSearch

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

struct RootToolbarLayout: Equatable {
    let groups: [RootToolbarGroup]
    let reservesQuerySpace: Bool

    init(_ page: LibraryDestination, coverSearch: Bool = false, expanded: Bool = true, topic: Bool = false, reservesQuerySpace: Bool = false) {
        self.reservesQuerySpace = page == .search && reservesQuerySpace
        let task = RootToolbarGroup(.task, ["root-task-center"])
        let settings = RootToolbarGroup(.task, ["root-settings", "root-task-center"])
        switch page {
        case .home:
            groups = [.init(.shuffle, ["home-shuffle"]), task]
        case .search:
            let mode = RootToolbarGroup(.mode, ["search-mode-broad", "search-mode-exact"])
            let sort = coverSearch ? ["search-grouping"] : ["search-sort-menu", "search-sort-direction", "search-grouping"]
            groups = (coverSearch ? [] : [mode]) + [.init(.sorting, sort),
                .init(.layout, expanded ? SearchResultLayout.allCases.map { "search-layout-" + $0.rawValue } : ["search-layout-menu"]),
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
            groups = (topic ? [.init(.topic, ["unified-topic-layout"])] : []) + [settings]
        case .library, .collection:
            groups = [settings]
        }
    }

    var trailing: [RootToolbarGroup] { groups.filter { $0.id.region == .trailing } }
    var items: Set<String> { Set(groups.flatMap(\.items)) }
    func group(for item: String) -> RootToolbarCapsule? { groups.first { $0.items.contains(item) }?.id }
}
