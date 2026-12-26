import Foundation
import GRDB
import Testing
@testable import NyaEHCore

@MainActor
struct BookDetailManagementTests {
    private struct Credentials: CredentialStore {
        func string(forKey key: String) -> String { "" }
        func set(_ value: String, forKey key: String) {}
        func removeValue(forKey key: String) {}
    }

    private func context() throws -> (CatalogStore, AppPreferences) {
        let domain = TestRunResources.newDefaultsDomain()
        let defaults = try #require(UserDefaults(suiteName: domain))
        let preferences = AppPreferences(userDefaults: defaults, credentialStore: Credentials(),
            applicationLanguageDefaults: defaults, applicationLanguageDomain: domain, libraryBookmarks: .ordinary)
        let db = try DatabaseQueue()
        try DatabaseMigrator.nyaeh.migrate(db)
        let service = BookLibraryService(bookRepository: SQLiteLibraryBookRepository(dbQueue: db),
            metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db), tagVisualAssetService: nil,
            tagTranslationUpdateService: nil)
        return (CatalogStore(service: service), preferences)
    }

    @Test func fullToolbarsAndNestedVisits() throws {
        let (catalog, preferences) = try context()
        let source: [LibraryRoute] = [.workDetail(3), .bookDetail("8")]
        let visits = WorkDetailRouteScrollOffsetStore()
        let sourceVisit = visits.bookVisit(in: source, at: 1)
        sourceVisit.verticalOffset = 380
        let targets: [BookDetailManagementTarget] = [.file, .resource(3), .relationship(4, peer: 3), .series("1"), .versions("2")]
        for target in targets {
            let visit = BookDetailManagementVisit(bookID: "8", target: target, catalog: catalog, preferences: preferences)
            defer { visit.finish() }
            let route = LibraryRoute.management(visit)
            let page = source + [route]
            let toolbar = RootToolbarLayout(.search, route: route)
            #expect(toolbar.items == RootToolbarLayout(target.destination).items)
            #expect(toolbar.items.contains("root-task-center"))
            let nested = LibraryNavigationPathReducer.pathAfterOpeningBook("8", source: .management, currentPath: page)
            #expect(nested == page + [.bookDetail("8")])
            #expect(Set(visits.layers(for: nested).map(\.id)).count == nested.count)
            #expect(visits.bookVisit(in: nested, at: 3) !== sourceVisit)
            let back = LibraryNavigationPathReducer.pathAfterGoingBack(from: nested)
            #expect(back == page)
            #expect(LibraryNavigationPathReducer.pathAfterGoingBack(from: back) == source)
            visits.pruneAfterPathChange(oldPath: nested, newPath: source)
            #expect(visits.bookVisit(in: source, at: 1).verticalOffset == 380)
        }
    }

    @Test func groupCommandsRejectChangedMembership() {
        var book = LibraryBook(databaseID: 8, title: "Example", hash: "A", filepath: "/offline/book.cbz",
                               collectionID: 11, versionGroupID: 12, isPrimaryVersion: false)
        #expect(BookDetailManagementTarget.series("11").matchesGroup(of: book))
        #expect(BookDetailManagementTarget.versions("12").matchesGroup(of: book))
        book.collectionID = 13
        book.versionGroupID = nil
        #expect(!BookDetailManagementTarget.series("11").matchesGroup(of: book))
        #expect(!BookDetailManagementTarget.versions("12").matchesGroup(of: book))
    }

    @Test func fileRevealValidatesIdentityAndRestoresBrowser() async throws {
        let (catalog, preferences) = try context()
        let base = TestRunResources.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            .resolvingSymlinksInPath()
        let root = base.appendingPathComponent("Library", isDirectory: true)
        let folder = root.appendingPathComponent("Nested/Shelf", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let book = folder.appendingPathComponent("Book.cbz")
        try Data().write(to: book)
        try preferences.setLibraryRoot(url: root)
        let store = LibraryFileStore(catalog: catalog, journalDirectory: base)
        store.configure(preferences)
        store.filter = .folder
        store.query = "Nested"
        let target = try LibraryFileStore.DetailLocation.resolve(path: book.path, access: preferences.libraryAccess)
        let restore = try store.locate(target, preferences: preferences)
        await store.load()
        #expect(store.directory == folder.path)
        #expect(store.selection == [book.path])
        #expect(store.detailRevealID == book.path)
        #expect(store.filter == .all && store.query.isEmpty)
        restore()
        #expect(store.directory == root.path)
        #expect(store.filter == .folder && store.query == "Nested")
        #expect(store.selection.isEmpty)
        let secondRestore = try store.locate(target, preferences: preferences)
        try Data([1, 2, 3]).write(to: book)
        await store.load()
        #expect(store.selection.isEmpty && store.detailRevealID == nil)
        #expect(store.error != nil)
        secondRestore()
        let outside = base.appendingPathComponent("Outside.cbz")
        try Data().write(to: outside)
        #expect(throws: LibraryFileIssue.unsafe) {
            try LibraryFileStore.DetailLocation.resolve(path: outside.path, access: preferences.libraryAccess)
        }
    }
}
