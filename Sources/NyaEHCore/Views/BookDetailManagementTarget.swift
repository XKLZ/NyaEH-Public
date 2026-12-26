import SwiftUI

/// The source edition is resolved again when a command is invoked. Only the
/// requested tag and group identities cross the detail/management boundary.
enum BookDetailManagementTarget: Equatable, Sendable {
    case file
    case resource(Tag.DatabaseID)
    case relationship(Tag.DatabaseID, peer: Tag.DatabaseID? = nil)
    case series(BookCollection.ID)
    case versions(BookVersionGroup.ID)
}

struct BookDetailManagementNavigation: Sendable {
    let open: @MainActor (LibraryBook.ID, BookDetailManagementTarget) -> Void
}

extension EnvironmentValues {
    @Entry var bookDetailManagement: BookDetailManagementNavigation?
}

extension BookDetailManagementTarget {
    var destination: LibraryDestination {
        switch self {
        case .file: .fileManagement
        case .resource: .resourceManagement
        case .relationship: .relationshipManagement
        case .series: .collectionManagement
        case .versions: .versionManagement
        }
    }

    func matchesGroup(of book: LibraryBook) -> Bool {
        switch self {
        case .series(let id): book.collectionID.map(String.init) == id
        case .versions(let id): book.versionGroupID.map(String.init) == id
        default: true
        }
    }
}

/// The route owns its transient filters and draft, even while another book covers it.
/// Group IDs and the physical file browser are shared by the catalog, so restore
/// their previous selections in stack order when removing the route.
@MainActor
final class BookDetailManagementVisit: Identifiable, Hashable {
    nonisolated let id = UUID()
    nonisolated let target: BookDetailManagementTarget
    let bookID: LibraryBook.ID
    let resources: ResourceManagementStore?
    let resourceBrowser: ResourceBrowserState?
    let relations: RelationshipManagementStore?
    let browser: ManagementBrowserState?
    private let restore: @MainActor () -> Void
    nonisolated var destination: LibraryDestination { target.destination }
    nonisolated static func == (lhs: BookDetailManagementVisit, rhs: BookDetailManagementVisit) -> Bool { lhs === rhs }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(id) }

    init(bookID: LibraryBook.ID, target: BookDetailManagementTarget,
         catalog: CatalogStore, preferences: AppPreferences,
         restoreFiles: @escaping @MainActor () -> Void = {}) {
        self.bookID = bookID
        self.target = target
        resources = target.destination == .resourceManagement ? ResourceManagementStore(catalog: catalog) : nil
        resourceBrowser = resources == nil ? nil : ResourceBrowserState()
        relations = target.destination == .relationshipManagement ? RelationshipManagementStore(catalog: catalog) : nil
        switch target {
        case .series(let id):
            browser = ManagementBrowserState(series: true, preferences: preferences)
            let previous = catalog.selectedCollectionID
            restore = { catalog.selectedCollectionID = previous.flatMap { catalog.collection(id: $0)?.id } }
            catalog.selectedCollectionID = id
        case .versions(let id):
            browser = ManagementBrowserState(series: false, preferences: preferences)
            let previous = catalog.selectedVersionGroupID
            restore = { catalog.selectedVersionGroupID = previous.flatMap { catalog.versionGroup(id: $0)?.id } }
            catalog.selectedVersionGroupID = id
        default:
            browser = nil
            restore = restoreFiles
        }
    }

    func finish() { restore() }
}

struct BookDetailManagementRequest: Identifiable {
    let id = UUID()
    let bookID: LibraryBook.ID
    let target: BookDetailManagementTarget
    let path: [LibraryRoute]
}
