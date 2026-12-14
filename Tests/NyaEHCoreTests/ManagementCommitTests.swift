import Foundation
import GRDB
import Testing
@testable import NyaEHCore

@MainActor
struct ManagementCommitTests {
    struct Fixture {
        let db: DatabaseQueue
        let books: SQLiteLibraryBookRepository
        let series: SQLiteCollectionRecommendationRepository
        let versions: SQLiteVersionRecommendationRepository
        let service: BookLibraryService
        init() throws {
            db = try DatabaseQueue()
            try DatabaseMigrator.nyaeh.migrate(db)
            books = SQLiteLibraryBookRepository(dbQueue: db)
            series = SQLiteCollectionRecommendationRepository(dbQueue: db)
            versions = SQLiteVersionRecommendationRepository(dbQueue: db)
            service = BookLibraryService(bookRepository: books, metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db),
                collectionRepository: SQLiteCollectionRepository(dbQueue: db), versionGroupRepository: SQLiteVersionGroupRepository(dbQueue: db),
                versionRecommendationRepository: versions, collectionRecommendationRepository: series,
                tagTranslationUpdateService: nil, coverCache: nil)
            for number in 1...5 {
                _ = try books.insert(LibraryBook(title: "Atlas \(number)", hash: "book-\(number)",
                                                 filepath: "/synthetic/atlas-\(number).cbz", exist: true))
            }
        }
        func seedSeries() throws -> CollectionRecommendationDisplayItem {
            try series.replacePending(with: [.init(kind: .createCollection, targetCollectionID: nil, bookIDs: [2,1],
                                                   score: 90, reasons: ["title"], fingerprint: "collection-create:1.2")])
            return try #require(service.loadCreateCollectionRecommendations().first)
        }
    }

    @Test func seriesCreationUsesPreviewAndKeepsFocus() async throws {
        let fixture = try Fixture()
        let original = try fixture.service.createCollection(name: "Stay Here")
        let item = try fixture.seedSeries()
        let store = CatalogStore(service: fixture.service)
        store.refresh()
        store.selectedCollectionID = original.id
        let preview = SeriesRecommendationPreview(item: item, collection: nil, existing: [], fallbackName: "New Series")
        #expect(try fixture.service.loadCollections().count == 1)
        #expect(preview.orderedIDs == [1,2])
        var response: ManagementReviewResult?
        store.reviewSeries(preview, accept: true, useSemanticSimilarity: false) { response = $0 }
        await store.waitForOrganizationMutations()
        await store.waitForCollectionRecommendationRefresh()
        let created = try #require(store.collections.first { $0.id != original.id })
        #expect(response == .success(createdID: created.id))
        #expect(created.name == preview.name)
        #expect(store.displayBooks(in: created).compactMap(\.databaseID) == preview.orderedIDs)
        #expect(store.selectedCollectionID == original.id)
    }

    @Test(arguments: [true, false])
    func changesSincePreviewPreventBothDecisions(accept: Bool) async throws {
        let fixture = try Fixture()
        let item = try fixture.seedSeries()
        let store = CatalogStore(service: fixture.service)
        store.refresh()
        let preview = SeriesRecommendationPreview(item: item, collection: nil, existing: [], fallbackName: "New Series")
        try await fixture.db.write { db in try db.execute(sql: "UPDATE library_books SET title = 'Revised' WHERE id = 2") }
        var response: ManagementReviewResult?
        store.reviewSeries(preview, accept: accept, useSemanticSimilarity: false) { response = $0 }
        await store.waitForOrganizationMutations()
        #expect(response == .stale)
        #expect(try fixture.service.loadCollections().isEmpty)
        #expect(try fixture.service.loadCreateCollectionRecommendations().count == 1)
        #expect(store.createCollectionRecommendations.first?.books.first?.title == "Revised")
    }

    @Test func addingSeriesMemberMatchesFinalOrder() async throws {
        let fixture = try Fixture()
        let group = try fixture.service.createCollection(name: "Atlas")
        for id: Int64 in [3,1] {
            let book = try #require(try fixture.books.fetch(id: id))
            try fixture.service.addBook(book, to: group)
        }
        try fixture.series.replacePending(with: [.init(kind: .addToCollection, targetCollectionID: group.databaseID,
            bookIDs: [2], score: 90, reasons: [], fingerprint: "qa-join")])
        let store = CatalogStore(service: fixture.service)
        store.refresh()
        store.selectedCollectionID = group.id
        let groupID = try #require(group.databaseID)
        let item = try #require(fixture.service.loadAddToCollectionRecommendations(collectionID: groupID).first)
        let preview = SeriesRecommendationPreview(item: item, collection: group, existing: store.displayBooks(in: group), fallbackName: group.name)
        #expect(preview.orderedIDs == [1,2,3])
        var response: ManagementReviewResult?
        store.reviewSeries(preview, accept: true, useSemanticSimilarity: false) { response = $0 }
        await store.waitForOrganizationMutations()
        await store.waitForCollectionRecommendationRefresh()
        #expect(response == .success(createdID: nil))
        #expect(store.displayBooks(in: group).compactMap(\.databaseID) == preview.orderedIDs)
    }
}

extension ManagementCommitTests {
    @Test func versionPreviewMatchesCreationAndAddition() async throws {
        let fixture = try Fixture()
        let original = try fixture.service.createVersionGroup(with: [])
        try await fixture.db.write { db in
            try db.execute(sql: "UPDATE library_books SET version_label = 'Custom' WHERE id = 1")
        }
        try fixture.versions.replacePending(with: [.init(kind: .createGroup, targetVersionGroupID: nil, bookIDs: [2, 1],
            score: 90, reasons: ["title"], fingerprint: "create:1.2")])
        let store = CatalogStore(service: fixture.service)
        store.refresh()
        store.selectedVersionGroupID = original.id
        let item = try #require(fixture.service.loadCreateVersionGroupRecommendations().first)
        let preview = VersionRecommendationPreview(item: item, group: nil, existing: [])
        #expect(preview.books.first(where: \.isPrimaryVersion)?.databaseID == 2)
        #expect(preview.books.last?.versionLabel == "Custom")
        #expect(try fixture.service.loadVersionGroups().count == 1)
        var result: ManagementReviewResult?
        store.reviewVersions(preview, accept: true) { result = $0 }
        await store.waitForOrganizationMutations()
        let group = try #require(store.versionGroups.first { $0.id != original.id })
        let groupID = try #require(group.databaseID)
        #expect(result == .success(createdID: group.id))
        #expect(store.selectedVersionGroupID == original.id)
        let existing = store.books(inVersionGroup: group)
        for book in preview.books {
            let saved = try #require(existing.first { $0.id == book.id })
            #expect(saved.isPrimaryVersion == book.isPrimaryVersion)
            #expect(saved.versionLabel == book.versionLabel)
        }
        try fixture.versions.replacePending(with: [.init(kind: .addToGroup, targetVersionGroupID: groupID, bookIDs: [3],
            score: 80, reasons: [], fingerprint: "qa-join")])
        let add = try #require(fixture.service.loadAddToVersionGroupRecommendations(groupID: groupID).first)
        let join = VersionRecommendationPreview(item: add, group: group, existing: existing)
        store.selectedVersionGroupID = group.id
        store.reviewVersions(join, accept: true) { result = $0 }
        await store.waitForOrganizationMutations()
        #expect(result == .success(createdID: nil))
        let after = try fixture.service.loadBooks(versionGroupID: groupID)
        #expect(after.count == 3)
        #expect(after.first(where: \.isPrimaryVersion)?.databaseID == 2)
        #expect(after.first { $0.databaseID == 3 }?.versionLabel == join.books.last?.versionLabel)
    }

    @Test func versionReviewRejectsReplacedPrimary() async throws {
        let fixture = try Fixture()
        let group = try fixture.service.createVersionGroup(with: fixture.books.fetch(id: 1).map { [$0] } ?? [])
        let id = try #require(group.databaseID)
        try fixture.versions.replacePending(with: [.init(kind: .addToGroup, targetVersionGroupID: id, bookIDs: [2],
            score: 80, reasons: [], fingerprint: "qa-join")])
        let store = CatalogStore(service: fixture.service)
        store.refresh()
        store.selectedVersionGroupID = group.id
        let item = try #require(fixture.service.loadAddToVersionGroupRecommendations(groupID: id).first)
        let preview = VersionRecommendationPreview(item: item, group: group, existing: store.books(inVersionGroup: group))
        let replacement = try #require(try fixture.books.fetch(id: 3))
        try fixture.service.addBook(replacement, toVersionGroup: group, isPrimary: true)
        var result: ManagementReviewResult?
        store.reviewVersions(preview, accept: true) { result = $0 }
        await store.waitForOrganizationMutations()
        #expect(result == .stale)
        #expect(try fixture.service.loadBooks(versionGroupID: id).count == 2)
        #expect(try fixture.service.loadAddToVersionGroupRecommendations(groupID: id).count == 1)
    }
}
