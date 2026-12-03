import Foundation
import GRDB
import Testing
@testable import NyaEHCore

@MainActor
@Suite("Task center lifecycle and run ownership", .serialized)
struct TaskCenterStoreTests {
    private let strings = AppLocalizer(language: .en)

    @Test("two real scans retain two completed cards after reloading; the older card cannot cancel the next scan")
    func repeatedScans() async throws {
        let fixture = try Fixture()
        let store = fixture.store()
        store.scanLibrary(rootURL: fixture.library, localizer: strings)
        let first = try #require(cards(store, .scan).first)
        #expect(first.state == .running && first.canCancel && store.hasRunningTasks)
        try await idle(store)
        store.scanLibrary(rootURL: fixture.library, localizer: strings)
        let second = try #require(cards(store, .scan).first)
        #expect(second.id != first.id && second.state == .running)
        store.cancelTaskRun(id: first.id)
        #expect(store.isScanning)
        try await idle(store)
        let resumed = fixture.store()
        let history = cards(resumed, .scan)
        #expect(Set(history.map(\.id)) == [first.id, second.id])
        #expect(history.allSatisfy { $0.state == .completed && $0.endedAt != nil && $0.detail?.isEmpty == false && !$0.canCancel })
        #expect(!resumed.hasRunningTasks)
    }

    @Test("pause and resume share one run, and an abandoned process cannot resume a stale metadata queue")
    func pausedMetadata() async throws {
        let fixture = try Fixture()
        let store = fixture.store()
        let book = LibraryBook(title: "Test", hash: String(repeating: "a", count: 40), filepath: "unused.cbz", exist: true)
        let config = MetadataBatchConfiguration(fetchConfiguration: .init(site: .eHentai))
        store.startMetadataBatch(books: [book], configuration: config, localizer: strings)
        let first = try #require(cards(store, .metadata).first)
        store.pauseTaskRun(id: first.id)
        #expect(cards(store, .metadata).first?.state == .paused && !store.hasRunningTasks)
        store.resumeTaskRun(id: first.id, localizer: strings)
        #expect(cards(store, .metadata).count == 1 && cards(store, .metadata).first?.state == .running)
        store.cancelTaskRun(id: first.id)
        store.startMetadataBatch(books: [book], configuration: config, localizer: strings)
        let second = try #require(cards(store, .metadata).first)
        store.cancelTaskRun(id: first.id)
        store.pauseTaskRun(id: first.id)
        #expect(store.hasRunningTasks && second.id != first.id)
        store.pauseTaskRun(id: second.id)
        let restarted = fixture.store()
        let after = cards(restarted, .metadata)
        #expect(after.first(where: { $0.id == first.id })?.state == .cancelled)
        #expect(after.first(where: { $0.id == second.id })?.state == .interrupted)
        #expect(after.allSatisfy { !$0.canResume && !$0.canCancel })
        restarted.resumeTaskRun(id: second.id, localizer: strings)
        #expect(!restarted.hasRunningTasks)
    }

    @Test("external import retry starts a fresh run; older failed cards retain their own error")
    func retryOwnership() async throws {
        let fixture = try Fixture()
        let store = fixture.store()
        store.importExhentaiMangaManager(from: fixture.library, localizer: strings)
        try await idle(store)
        let original = try #require(cards(store, .externalImport).first)
        #expect(original.state == .failed && original.canRetry && original.detail == NyaEHError.importUnavailable.localizedDescription)
        store.retryTaskRun(id: original.id, localizer: strings)
        let retry = try #require(cards(store, .externalImport).first)
        #expect(retry.id != original.id && retry.state == .running)
        store.retryTaskRun(id: original.id, localizer: strings)
        store.cancelTaskRun(id: original.id)
        try await idle(store)
        let history = cards(store, .externalImport)
        #expect(history.count == 2 && history.allSatisfy { $0.state == .failed })
        #expect(history.first(where: { $0.id == original.id })?.canRetry == false)
        #expect(history.first(where: { $0.id == retry.id })?.canRetry == true)
        #expect(!store.hasRunningTasks)
    }

    @Test("cancelling one recommendation leaves the other worker, and offline service failures are recorded by kind")
    func distinctWorkers() async throws {
        let fixture = try Fixture()
        let store = fixture.store()
        store.refreshCollectionRecommendations(localizer: strings)
        store.refreshVersionRecommendations(localizer: strings)
        let id = try #require(cards(store, .collectionRecommendations).first?.id)
        store.cancelTaskRun(id: id)
        #expect(!store.isRefreshingCollectionRecommendations && store.isRefreshingVersionRecommendations)
        store.rebuildWorkCharacterIndex(localizer: strings)
        store.rebuildCoverVectorIndex(localizer: strings)
        store.rebuildSemanticTitleVectorIndex(localizer: strings)
        await store.updateTagTranslations(localizer: strings)
        try await idle(store)
        #expect(cards(store, .collectionRecommendations).first?.state == .cancelled)
        for kind in [LibraryTaskKind.versionRecommendations, .workCharacterIndex, .coverVectors, .semanticTitleVectors, .tagTranslations] {
            let card = try #require(cards(store, kind).first)
            #expect(card.state == .failed && card.detail?.isEmpty == false)
        }
        #expect(!store.hasRunningTasks)
    }

    @Test("a history write error leaves the real scan result intact")
    func historyWriteFailure() async throws {
        let fixture = try Fixture()
        let store = fixture.store()
        try await fixture.database.dbQueue.write { db in
            try db.execute(sql: """
                CREATE TRIGGER reject_scan_card BEFORE UPDATE OF state ON task_center_runs
                WHEN NEW.kind = 'scan' BEGIN SELECT RAISE(ABORT, 'test history failure'); END
                """)
        }
        store.scanLibrary(rootURL: fixture.library, localizer: strings)
        try await idle(store)
        let result = try #require(cards(store, .scan).first)
        #expect(result.state == .completed && store.scanSummary?.isEmpty == false)
        #expect(store.taskHistory.error?.contains("test history failure") == true)
    }

    private func cards(_ store: CatalogStore, _ kind: LibraryTaskKind) -> [LibraryTaskSnapshot] {
        store.taskCenterSnapshots(localizer: strings).filter { $0.kind == kind }
    }

    private func idle(_ store: CatalogStore) async throws {
        for _ in 0..<500 where store.hasRunningTasks {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(!store.hasRunningTasks)
    }

    private struct Fixture {
        let database: DatabaseManager
        let library: URL
        let service: BookLibraryService

        init() throws {
            let root = TestRunResources.directory.appendingPathComponent(UUID().uuidString)
            library = root.appendingPathComponent("Synthetic", isDirectory: true)
            try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
            database = try DatabaseManager(path: root.appendingPathComponent("NyaEH.sqlite").path)
            service = BookLibraryService(bookRepository: SQLiteLibraryBookRepository(dbQueue: database.dbQueue),
                metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: database.dbQueue),
                importPipelineRepository: SQLiteImportPipelineRepository(dbQueue: database.dbQueue),
                tagTranslationUpdateService: nil, coverCache: nil)
        }

        @MainActor func store() -> CatalogStore {
            let store = CatalogStore(service: service)
            store.refresh()
            return store
        }
    }
}
