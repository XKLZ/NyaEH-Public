import Foundation
import GRDB
import Testing
@testable import NyaEHCore

@Suite("Persistent task executions")
struct TaskRunRepositoryTests {
    @Test("v24 migration restores active batches and the latest completed cards, keeping the full import history and original backup")
    func backfillAndRetention() throws {
        let root = TestRunResources.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = root.appendingPathComponent("library.sqlite").path
        let old = try DatabaseQueue(path: path)
        try DatabaseMigrator.nyaeh.migrate(old, upTo: "v24_import_review")
        try old.write { db in
            for id in 1...53 {
                try db.execute(sql: """
                    INSERT INTO import_pipeline_batches(id,status,stage,total_count,created_at,completed_at,updated_at)
                    VALUES(?,'completed','completed',2,1,?,?)
                    """, arguments: [id,id,id])
            }
            try db.execute(sql: """
                INSERT INTO import_pipeline_batches(id,status,stage,total_count,ready_count,created_at,updated_at)
                VALUES(54,'waitingForReview','metadata',3,1,1,2);
                """)
        }
        try old.close()
        let manager = try DatabaseManager(path: path)
        let repo = SQLiteTaskRunRepository(dbQueue: manager.dbQueue)
        let runs = try repo.runs()
        #expect(runs.map(\.id) == ["import-54"] + (4...53).reversed().map { "import-" + String($0) })
        #expect(runs.first?.state == .waitingForReview && runs.first?.completedCount == 1)
        #expect(runs.first?.totalCount == 3 && runs.last?.endedAt == 4)
        #expect(try manager.dbQueue.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM import_pipeline_batches") } == 54)
        let backups = LibraryBackupService(databaseManager: manager, appDataURL: root)
        let contents = try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Backups"), includingPropertiesForKeys: nil)
        let before = try #require(contents.first { $0.lastPathComponent.hasPrefix("preMigration-") })
        #expect(try backups.validate(packageURL: before).schemaVersion == 24)
        let ordinary = try repo.begin(kind: .scan)
        try repo.update(id: ordinary.id, state: .failed, detail: "scanner failed", fractionCompleted: nil)
        #expect(try repo.runs().count == 51)
        #expect(try !repo.runs().contains { $0.id == "import-4" })
        let exported = try backups.export(to: root.appendingPathComponent("task-history.nyaehbackup"))
        #expect(exported.manifest.schemaVersion == LibraryBackupService.currentSchemaVersion)
        _ = try backups.restore(from: before)
        #expect(try repo.runs() == runs)
        _ = try backups.restore(from: exported.packageURL)
        #expect(try repo.runs().first { $0.id == ordinary.id }?.detail == "scanner failed")
    }

    @Test("one import card follows real repository writes, observes progress and rolls back with its batch")
    func importLifecycle() throws {
        let db = try DatabaseQueue()
        try DatabaseMigrator.nyaeh.migrate(db)
        let books = SQLiteLibraryBookRepository(dbQueue: db)
        let pipeline = SQLiteImportPipelineRepository(dbQueue: db)
        let service = BookLibraryService(bookRepository: books, metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db))
        let book = try books.insert(LibraryBook(title: "Book", hash: "test", filepath: "/fixture/book.zip"))
        try pipeline.reconcile(books: [book])
        var batch = try #require(try pipeline.createBatchFromPendingItems())
        let id = "import-" + String(batch.id)
        var member = try #require(try pipeline.importReviewMembers(batchID: batch.id).first)
        try db.write { db in
            try db.execute(sql: """
                CREATE TEMP TABLE card_writes(i INTEGER);
                CREATE TEMP TRIGGER count_writes AFTER UPDATE ON task_center_runs BEGIN
                    INSERT INTO card_writes VALUES(1);
                END;
                """)
        }
        member.decision = .localOnly
        member = try pipeline.saveImportReviewMember(member)
        #expect(try service.taskRuns().first?.completedCount == 1)
        #expect(try db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM card_writes") } == 0)
        try db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER reject_stage AFTER UPDATE ON task_center_runs WHEN NEW.state='running'
                BEGIN SELECT RAISE(ABORT,'test rollback'); END;
                """)
        }
        #expect(throws: DatabaseError.self) {
            try pipeline.commitImportReview(batchID: batch.id, expectedRevisions: [member.bookID: member.revision])
        }
        #expect(try service.taskRuns().first?.batchStage == .metadata)
        #expect(try pipeline.fetchItems(batchID: batch.id).first?.stage == .metadataPending)
        try db.write { try $0.execute(sql: "DROP TRIGGER reject_stage") }
        try pipeline.commitImportReview(batchID: batch.id, expectedRevisions: [member.bookID: member.revision])
        try pipeline.recoverInterruptedWork()
        try service.recoverTaskRuns()
        var card = try #require(try service.taskRuns().first)
        #expect(card.id == id && card.state == .paused && card.batchStage == .versionAnalysis)
        batch = try #require(try pipeline.fetchActiveBatch())
        batch.stage = .versionReview
        batch.status = .waitingForReview
        batch.reviewCount = 2
        try pipeline.updateBatch(batch)
        card = try #require(try service.taskRuns().first)
        #expect(card.id == id && card.state == .waitingForReview && card.pendingReviewCount == 2)
        batch.stage = .collectionAnalysis
        batch.status = .running
        try pipeline.updateBatch(batch)
        batch.stage = .collectionReview
        batch.status = .waitingForReview
        try pipeline.updateBatch(batch)
        #expect(try service.taskRuns().first?.batchStage == .collectionReview)
        batch.stage = .completed
        batch.status = .completed
        batch.completedAt = Timestamp.nowMilliseconds()
        try pipeline.updateBatch(batch)
        try db.write { try LibraryConsistency.deleteBook($0, id: member.bookID) }
        let history = try service.taskRuns()
        #expect(history.count == 1 && history[0].state == .completed && history[0].endedAt == batch.completedAt)
        #expect(history[0].completedCount == 1)
    }

    @Test("ordinary runs are distinct, survive reopening, reject stale completions and keep reasons on interruption")
    func ordinaryLifecycle() throws {
        let root = TestRunResources.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = root.appendingPathComponent("library.sqlite").path
        let db = try DatabaseManager(path: path)
        let repo = SQLiteTaskRunRepository(dbQueue: db.dbQueue)
        let first = try repo.begin(kind: .scan)
        try repo.update(id: first.id, state: .failed, detail: "Disk unavailable", fractionCompleted: 0.3)
        let second = try repo.begin(kind: .scan)
        let paused = try repo.begin(kind: .metadata)
        let interrupted = try repo.begin(kind: .externalImport)
        try repo.update(id: paused.id, state: .paused, detail: "Awaiting credentials", fractionCompleted: 0.7)
        try repo.update(id: first.id, state: .running, detail: nil, fractionCompleted: nil)
        try repo.update(id: second.id, state: .cancelled, detail: "User cancelled", fractionCompleted: nil)
        let restarted = SQLiteTaskRunRepository(dbQueue: try DatabaseManager(path: path).dbQueue)
        try restarted.recover()
        try restarted.recover()
        let history = try restarted.runs()
        #expect(Set(history.map(\.id)).count == 4 && history.allSatisfy { $0.endedAt != nil })
        #expect(history.first { $0.id == first.id }?.state == .failed)
        #expect(history.first { $0.id == first.id }?.detail == "Disk unavailable")
        #expect(history.first { $0.id == second.id }?.state == .cancelled)
        #expect(history.first { $0.id == paused.id }?.state == .interrupted)
        #expect(history.first { $0.id == paused.id }?.detail == "Awaiting credentials")
        #expect(history.first { $0.id == paused.id }?.fractionCompleted == 0.7)
        #expect(history.first { $0.id == interrupted.id }?.state == .interrupted)
    }

    @Test("in-memory task repositories can be injected per service without touching an application database")
    func isolatedServices() throws {
        let db = try DatabaseQueue()
        func makeService() -> BookLibraryService {
            BookLibraryService(bookRepository: SQLiteLibraryBookRepository(dbQueue: db),
                               metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db),
                               taskRunRepository: SQLiteTaskRunRepository(), tagVisualAssetService: nil,
                               tagTranslationUpdateService: nil, coverCache: nil)
        }
        let service = makeService()
        let first = try service.beginTaskRun(kind: .scan)
        #expect(try service.taskRuns().map(\.id) == [first.id])
        #expect(try makeService().taskRuns().isEmpty)
        #expect(throws: NyaEHError.self) { try service.beginTaskRun(kind: .importPipeline) }
    }
}
