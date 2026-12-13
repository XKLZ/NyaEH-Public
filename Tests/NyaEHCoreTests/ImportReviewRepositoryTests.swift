import Foundation
import GRDB
import Testing
@testable import NyaEHCore

@Suite("Import review persistence", .serialized)
struct ImportReviewRepositoryTests {
    @Test("two editions with the same SHA1 commit independent galleries atomically and survive clearing one edition")
    func atomicEditionBindings() throws {
        let fixture = try Fixture()
        let first = try fixture.add("A", pages: 40), second = try fixture.add("B")
        let batch = try fixture.start([first, second])
        let members = try fixture.pipeline.importReviewMembers(batchID: batch.id)
        var a = members[0], b = members[1]
        var aChoice = fixture.candidate(1)
        aChoice.metadata?.pages = 38
        aChoice.evidence = ["sha1"]
        let bChoice = fixture.candidate(2)
        a.search = ImportCandidateSearch(candidates: [aChoice], preselectedID: aChoice.id)
        #expect(a.automaticCandidate?.id == aChoice.id)
        try fixture.pipeline.saveImportReviewMember(a)
        #expect(throws: ImportReviewStorageError.self) { try fixture.pipeline.saveImportReviewMember(a) }
        #expect(throws: ImportReviewStorageError.self) { try confirm(fixture.pipeline, batchID: batch.id) }
        #expect(try fixture.metadata.fetch(for: first) == nil)
        #expect(try fixture.books.fetch(id: a.bookID)?.title == "A")
        #expect(try fixture.tags.tags(forBookID: a.bookID).isEmpty)

        b.search = ImportCandidateSearch(candidates: [bChoice], queries: ["edition B"])
        b.decision = .selected(bChoice.id)
        try fixture.pipeline.saveImportReviewMember(b)
        // The second write fails after the first projection, tag rebuild and binding have run.
        try fixture.db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER fail_second_binding BEFORE INSERT ON book_gallery_bindings
                WHEN NEW.book_id = \(b.bookID) BEGIN SELECT RAISE(ABORT,'injected failure'); END
                """)
        }
        #expect(throws: DatabaseError.self) { try confirm(fixture.pipeline, batchID: batch.id) }
        #expect(try fixture.metadata.fetch(for: first) == nil)
        #expect(try fixture.books.fetch(id: a.bookID)?.title == "A")
        #expect(try fixture.tags.tags(forBookID: a.bookID).isEmpty)
        #expect(try fixture.pipeline.fetchActiveBatch()?.stage == .metadata)
        let rolledBack = try #require(try fixture.pipeline.importReviewMembers(batchID: batch.id).first)
        #expect(rolledBack.decision == .undecided && rolledBack.confirmationSource == nil)
        try fixture.db.write { try $0.execute(sql: "DROP TRIGGER fail_second_binding") }
        try confirm(fixture.pipeline, batchID: batch.id)
        try confirm(fixture.pipeline, batchID: batch.id)
        #expect(try fixture.metadata.fetch(for: first)?.galleryID == 1)
        #expect(try fixture.metadata.fetch(for: second)?.galleryID == 2)
        #expect(try fixture.metadata.candidates(hash: first.hash).count == 2)
        #expect(try fixture.pipeline.fetchItems(batchID: batch.id).allSatisfy { $0.stage == .versionAnalysisPending })
        #expect(try fixture.tags.tags(forBookID: a.bookID).count == 1)
        try fixture.metadata.clear(for: first)
        #expect(try fixture.metadata.fetch(for: first) == nil)
        #expect(try fixture.metadata.fetch(for: second)?.title == "Gallery 2")
    }

    @Test("only a complete unique preselection with usable evidence and compatible page counts can advance automatically")
    func pagePolicyAndProvenance() throws {
        let fixture = try Fixture()
        let book = try fixture.add("A", pages: 50)
        var member = ImportReviewMember(batchID: 1, bookID: try #require(book.databaseID), book: book)
        var candidate = fixture.candidate(1)
        candidate.evidence = ["sha1"]
        let cases: [(Int?, ImportPageComparison.Kind, Bool)] = [
            (50,.equal,true), (49,.near,true), (51,.near,true), (45,.near,true), (55,.near,true),
            (44,.far,false), (56,.far,false), (0,.unknown,false), (-1,.unknown,false), (nil,.unknown,false)
        ]
        for (pages, kind, automatic) in cases {
            candidate.metadata?.pages = pages
            member.search = ImportCandidateSearch(candidates: [candidate], preselectedID: candidate.id)
            #expect(member.pageComparison.kind == kind)
            #expect(member.reviewCandidate == candidate)
            #expect((member.automaticCandidate != nil) == automatic)
            #expect(member.isReady == automatic)
            if !automatic {
                var explicit = member
                explicit.decision = .accepted(candidate.id)
                explicit.confirmationSource = .individual
                #expect(explicit.isReady)
            }
        }
        for local in [nil,0,-1] as [Int?] {
            #expect(ImportPageComparison(local: local, gallery: 50).kind == .unknown)
        }
        candidate.metadata?.pages = 50
        let valid = ImportCandidateSearch(candidates: [candidate], preselectedID: candidate.id)
        var forbidden = valid
        forbidden.isComplete = false
        var partial = valid
        partial.continuationURLs = [candidate.url]
        var failed = valid
        failed.error = "Detail request failed"
        var textOnly = valid
        textOnly.candidates[0].evidence = ["filename","cleanedFilename","keyword"]
        var ambiguous = valid
        ambiguous.candidates.append(fixture.candidate(2))
        var invalid = valid
        invalid.candidates[0].metadata?.galleryID = 2
        var unavailable = valid
        unavailable.candidates[0].metadata = nil
        var unselected = valid
        unselected.preselectedID = nil
        for search in [forbidden, partial, failed, textOnly, ambiguous, invalid, unavailable, unselected] {
            member.search = search
            #expect(member.reviewCandidate?.id == candidate.id)
            #expect(member.automaticCandidate == nil && !member.isReady)
        }
        member.search = ambiguous
        member.decision = .selected(ambiguous.candidates[1].id)
        #expect(member.reviewCandidate?.id == ambiguous.candidates[1].id)
        member.decision = .localOnly
        #expect(member.reviewCandidate == nil && member.isReady)
    }

    @Test("old review drafts recover new readiness without inventing a confirmation origin")
    func oldDraftCompatibility() throws {
        let fixture = try Fixture()
        let books = try ["Near","Far","Chosen"].map { try fixture.add($0, pages: 20) }
        let batch = try fixture.start(books)
        let rows = try fixture.pipeline.importReviewMembers(batchID: batch.id)
        for (index, var member) in rows.enumerated() {
            var candidate = fixture.candidate(Int64(index + 1))
            candidate.evidence = ["sha1"]
            candidate.metadata?.pages = index == 0 ? 21 : 40
            member.search = ImportCandidateSearch(candidates: [candidate], preselectedID: candidate.id)
            member.decision = [.undecided,.accepted(candidate.id),.selected(candidate.id)][index]
            // Optional provenance is absent from the pre-upgrade payload, exactly as older apps encoded it.
            let data = try JSONEncoder().encode(member)
            #expect(!String(decoding: data, as: UTF8.self).contains("confirmationSource"))
            try fixture.db.write { db in
                try db.execute(sql: "UPDATE import_review_members SET member=?,decided=? WHERE batch_id=? AND book_id=?",
                    arguments: [data, member.decision.isDecided, batch.id, member.bookID])
            }
        }
        try fixture.pipeline.recoverInterruptedWork()
        let recovered = try fixture.pipeline.importReviewMembers(batchID: batch.id)
        #expect(recovered.map(\.isReady) == [true,false,true])
        #expect(recovered.allSatisfy { $0.confirmationSource == nil })
        #expect(try fixture.pipeline.fetchActiveBatch()?.readyCount == 2)
        #expect(try fixture.db.read { db in
            try Bool.fetchAll(db, sql: "SELECT decided FROM import_review_members WHERE batch_id=? ORDER BY book_id", arguments: [batch.id])
        } == [true,false,true])
        #expect(throws: ImportReviewStorageError.self) { try confirm(fixture.pipeline, batchID: batch.id) }
        var far = recovered[1]
        far.confirmationSource = .individual
        try fixture.pipeline.saveImportReviewMember(far)
        try confirm(fixture.pipeline, batchID: batch.id)
        let history = try fixture.pipeline.importReviewMembers(batchID: batch.id)
        #expect(history.map(\.confirmationSource) == [.automaticBatch,.individual,nil])
    }

    @Test("page counts changing in a remote preview or a local rescan invalidate old confirmation, membership revisions and prior writes")
    func pageCountChanged() throws {
        let fixture = try Fixture()
        var book = try fixture.add("Pages", pages: 50)
        let batch = try fixture.start([book])
        var member = try #require(try fixture.pipeline.importReviewMembers(batchID: batch.id).first)
        var candidate = fixture.candidate(1)
        candidate.metadata?.pages = 50
        candidate.evidence = ["sha1"]
        member.search = ImportCandidateSearch(candidates: [candidate], preselectedID: candidate.id)
        member.decision = .accepted(candidate.id)
        member = try fixture.pipeline.saveImportReviewMember(member)
        let originalRevision = member.revision
        member.search?.candidates[0].metadata?.pages = 56
        member = try fixture.pipeline.saveImportReviewMember(member)
        #expect(member.decision == .undecided && member.confirmationSource == nil && !member.isReady)
        #expect(member.pageComparison.kind == .far)
        member.decision = .selected(candidate.id)
        member = try fixture.pipeline.saveImportReviewMember(member)
        #expect(member.isReady)
        #expect(throws: ImportReviewStorageError.self) {
            try fixture.pipeline.commitImportReview(batchID: batch.id, expectedRevisions: [member.bookID: originalRevision])
        }
        book.fileCount = 56
        book = try fixture.books.update(book)
        #expect(throws: ImportReviewStorageError.self) { try confirm(fixture.pipeline, batchID: batch.id) }
        // A failed commit may return to a store that still holds the old projection.
        try fixture.pipeline.reconcile(books: [member.book])
        let updated = try #require(try fixture.pipeline.importReviewMembers(batchID: batch.id).first)
        #expect(updated.decision == .undecided && !updated.isReady)
        #expect(updated.pageComparison.kind == .equal && updated.bookAtImport?.fileCount == 50)
        #expect(try fixture.metadata.fetch(hash: book.hash) == nil)
    }

    @Test("a changed source invalidates stale edits; an explicit rescan refreshes the source within the immutable batch")
    func replaceSourceAndRetry() throws {
        let fixture = try Fixture()
        let original = try fixture.add("Source")
        let batch = try fixture.start([original])
        var member = try #require(try fixture.pipeline.importReviewMembers(batchID: batch.id).first)
        let choice = fixture.candidate(1)
        member.search = ImportCandidateSearch(candidates: [choice], preselectedID: choice.id)
        member.decision = .accepted(choice.id)
        try fixture.pipeline.saveImportReviewMember(member)
        let before = try #require(try fixture.pipeline.importReviewMembers(batchID: batch.id).first)
        var replacement = original
        replacement.hash = String(repeating: "b", count: 40)
        replacement.mtime = 200
        replacement = try fixture.books.update(replacement)
        try fixture.pipeline.reconcile(books: [replacement])
        #expect(throws: ImportReviewStorageError.self) { try fixture.pipeline.saveImportReviewMember(before) }
        let invalidated = try #require(try fixture.pipeline.importReviewMembers(batchID: batch.id).first)
        #expect(invalidated.decision == .undecided && invalidated.previousSearches.count == 1)
        var refreshed = try fixture.pipeline.prepareImportReviewRescan(batchID: batch.id, bookID: member.bookID, revision: invalidated.revision)
        #expect(refreshed.book.hash == replacement.hash && refreshed.bookAtImport?.hash == original.hash)
        refreshed.decision = .localOnly
        try fixture.pipeline.saveImportReviewMember(refreshed)
        try confirm(fixture.pipeline, batchID: batch.id)
        #expect(try fixture.pipeline.importLocalOnlyBookIDs() == [member.bookID])
        try fixture.db.write { try LibraryConsistency.deleteBook($0, id: member.bookID) }
        let deleted = try #require(try fixture.pipeline.importReviewMembers(batchID: batch.id).first)
        #expect(deleted.isDeleted && deleted.bookAtImport?.filepath == original.filepath)
        #expect(deleted.decision == .localOnly && deleted.previousSearches.count == 1)
        #expect(try fixture.pipeline.importReviewHistory().first?.deletedCount == 1)
        #expect(try fixture.pipeline.importLocalOnlyBookIDs().isEmpty)
    }

    @Test("v23 migration retains the original active stage and documents legacy gaps without importing a guessed gallery")
    func v23Upgrade() throws {
        let db = try DatabaseQueue()
        try DatabaseMigrator.nyaeh.migrate(db, upTo: "v23_backup_membership_event")
        let books = SQLiteLibraryBookRepository(dbQueue: db)
        let oldBook = try books.insert(LibraryBook(title: "Old", hash: "old", filepath: "/old.zip", status: .correct))
        let id = try #require(oldBook.databaseID)
        try db.write { connection in
            try connection.execute(sql: """
                INSERT INTO import_pipeline_batches(id,status,stage,total_count,created_at,updated_at)
                  VALUES(7,'completed','completed',3,1,3),(8,'waitingForReview','versionReview',1,4,5);
                """)
            try connection.execute(sql: """
                INSERT INTO import_pipeline_items(batch_id,book_id,source_hash,stage,metadata_source,created_at,updated_at)
                  VALUES(8,?,'old','versionReviewPending','hashSearch',4,5)
                """, arguments: [id])
        }
        try DatabaseMigrator.nyaeh.migrate(db)
        let repo = SQLiteImportPipelineRepository(dbQueue: db)
        #expect(try repo.fetchActiveBatch()?.stage == .versionReview)
        #expect(try repo.importReviewHistory().map(\.totalCount) == [1, 3])
        #expect(try repo.importReviewMembers(batchID: 7).isEmpty)
        let member = try #require(try repo.importReviewMembers(batchID: 8).first)
        #expect(member.decision == .legacyApplied)
        #expect(member.search == nil && member.events.count == 1)
    }

    @Test("completed stage outcomes and group names are snapshots, including local-only editions without recommendations")
    func stageOutcomeSurvivesGroupChanges() throws {
        let fixture = try Fixture()
        let book = try fixture.add("Grouped")
        let batch = try fixture.start([book])
        var member = try #require(try fixture.pipeline.importReviewMembers(batchID: batch.id).first)
        member.decision = .localOnly
        try fixture.pipeline.saveImportReviewMember(member)
        try confirm(fixture.pipeline, batchID: batch.id)
        try fixture.db.write { db in
            try db.execute(sql: """
                INSERT INTO book_collections(id,name,created_at,updated_at) VALUES(12,'Original series',1,1);
                """)
            try db.execute(sql: "UPDATE library_books SET collection_id=12 WHERE id=?", arguments: [member.bookID])
            try db.execute(sql: "UPDATE import_pipeline_batches SET stage='collectionAnalysis' WHERE id=?", arguments: [batch.id])
            try db.execute(sql: "UPDATE import_pipeline_batches SET stage='completed',status='completed' WHERE id=?", arguments: [batch.id])
            try db.execute(sql: "UPDATE book_collections SET name='Renamed' WHERE id=12")
        }
        let result = try #require(try fixture.pipeline.importReviewMembers(batchID: batch.id).first)
        let history = try #require(result.organizationHistory)
        #expect(history.contains { $0.kind == "version" && $0.outcome == "noRecommendation" })
        #expect(history.contains { $0.kind == "collection" && $0.targetID == 12 && $0.targetName == "Original series" })
        #expect(!history.contains { $0.targetName == "Renamed" })
    }

    @Test("accepting, dismissing and staling real recommendations preserves each decision, including a secondary edition in the collection wave")
    func organizationTransactionsAreTraced() throws {
        let fixture = try Fixture()
        let books = try ["First", "Translation", "Two", "Three"].map { try fixture.add($0) }
        let batch = try fixture.start(books)
        for var member in try fixture.pipeline.importReviewMembers(batchID: batch.id) {
            member.decision = .localOnly
            try fixture.pipeline.saveImportReviewMember(member)
        }
        try confirm(fixture.pipeline, batchID: batch.id)
        let ids = books.compactMap(\.databaseID)
        let groups = SQLiteVersionGroupRepository(dbQueue: fixture.db)
        try fixture.db.write { db in
            try db.execute(sql: """
                INSERT INTO version_recommendations(id,kind,score,fingerprint,status,created_at,updated_at)
                VALUES(31,'create_group',90,'editions','pending',1,1)
                """)
            for index in 0..<2 {
                try db.execute(sql: "INSERT INTO version_recommendation_members VALUES(31,?,?)", arguments: [ids[index], index])
            }
            try db.execute(sql: "UPDATE import_pipeline_batches SET stage='versionReview' WHERE id=?", arguments: [batch.id])
        }
        let group = try groups.acceptCreateVersionGroupRecommendation(recommendationID: 31, bookIDs: [ids[0],ids[1]], automaticLabels: [:])
        let groupID = try #require(group.databaseID)
        let primary = try #require(try fixture.books.fetchByVersionGroupID(groupID).first(where: \.isPrimaryVersion)?.databaseID)
        try fixture.db.write { db in
            try db.execute(sql: "UPDATE import_pipeline_batches SET stage='collectionAnalysis' WHERE id=?", arguments: [batch.id])
            for (recommendation, memberIDs) in [(41,[primary,ids[2]]),(42,[primary,ids[2]]),(43,[primary,ids[3]])] {
                try db.execute(sql: """
                    INSERT INTO collection_recommendations(id,kind,score,fingerprint,status,created_at,updated_at)
                    VALUES(?,'create_collection',90,?,'pending',2,2)
                    """, arguments: [recommendation, "fixture-\(recommendation)"])
                for (position, bookID) in memberIDs.enumerated() {
                    try db.execute(sql: "INSERT INTO collection_recommendation_members VALUES(?,?,?)", arguments: [recommendation,bookID,position])
                }
            }
            try db.execute(sql: "UPDATE import_pipeline_batches SET stage='collectionReview' WHERE id=?", arguments: [batch.id])
        }
        let recommendations = SQLiteCollectionRecommendationRepository(dbQueue: fixture.db)
        try recommendations.updateStatus(recommendationID: 41, status: .dismissed)
        let collections = SQLiteCollectionRepository(dbQueue: fixture.db)
        let series = try collections.acceptCreateCollectionRecommendation(recommendationID: 42,
            bookIDs: Array(ids.prefix(3)), orderedPrimaryBookIDs: [primary,ids[2]], name: "Chosen series")
        let reviewed = try fixture.pipeline.importReviewMembers(batchID: batch.id)
        for edition in reviewed.filter({ [ids[0],ids[1]].contains($0.bookID) }) {
            let events = try #require(edition.organizationHistory)
            #expect(events.contains { $0.recommendationID == 31 && $0.outcome == "accepted" && $0.targetID == group.databaseID })
            #expect(events.contains { $0.recommendationID == 41 && $0.outcome == "dismissed" })
            #expect(events.contains { $0.recommendationID == 42 && $0.outcome == "accepted" && $0.targetID == series.databaseID && $0.targetName == "Chosen series" })
            #expect(events.contains { $0.recommendationID == 43 && $0.outcome == "stale" })
        }
    }

    @Test("an interrupted pre-v24 wave reconciles its focus; stage and work items advance or roll back together")
    func atomicStageBoundary() throws {
        let fixture = try Fixture()
        let books = try ["Wave A","Wave B","Wave C"].map { try fixture.add($0) }
        var batch = try fixture.start(books)
        for var member in try fixture.pipeline.importReviewMembers(batchID: batch.id) {
            member.decision = .localOnly
            try fixture.pipeline.saveImportReviewMember(member)
        }
        try confirm(fixture.pipeline, batchID: batch.id)
        // Simulate a legacy crash between the second member write and the batch update.
        try fixture.db.write { db in
            try db.execute(sql: "UPDATE import_pipeline_items SET stage='versionReviewPending' WHERE book_id=?", arguments: [books[1].databaseID])
        }
        try fixture.pipeline.recoverInterruptedWork()
        #expect(try fixture.pipeline.fetchItems(batchID: batch.id).allSatisfy { $0.stage == .versionAnalysisPending })
        batch.stage = .versionReview
        batch.status = .waitingForReview
        try fixture.db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER fail_batch_boundary BEFORE UPDATE OF stage ON import_pipeline_batches BEGIN SELECT RAISE(ABORT,'fault'); END;
                """)
        }
        #expect(throws: DatabaseError.self) { try fixture.pipeline.updateBatch(batch) }
        #expect(try fixture.pipeline.fetchActiveBatch()?.stage == .versionAnalysis)
        #expect(try fixture.pipeline.fetchItems(batchID: batch.id).allSatisfy { $0.stage == .versionAnalysisPending })
        try fixture.db.write { db in try db.execute(sql: "DROP TRIGGER fail_batch_boundary") }
        try fixture.pipeline.updateBatch(batch)
        #expect(try fixture.pipeline.fetchItems(batchID: batch.id).allSatisfy { $0.stage == .versionReviewPending })
        batch.stage = .collectionAnalysis
        batch.status = .running
        try fixture.pipeline.updateBatch(batch)
        #expect(try fixture.pipeline.fetchItems(batchID: batch.id).allSatisfy { $0.stage == .collectionAnalysisPending })
        batch.stage = .completed
        batch.status = .completed
        try fixture.pipeline.updateBatch(batch)
        #expect(try fixture.pipeline.fetchItems(batchID: batch.id).allSatisfy { $0.stage == .completed && $0.completedAt != nil })
    }

    @Test("restoring a database-only backup recovers the original selections, candidate evidence, and read-only history")
    func backupRoundTrip() throws {
        let root = TestRunResources.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let manager = try DatabaseManager(path: root.appendingPathComponent("library.sqlite").path)
        let books = SQLiteLibraryBookRepository(dbQueue: manager.dbQueue)
        let repo = SQLiteImportPipelineRepository(dbQueue: manager.dbQueue)
        let book = try books.insert(LibraryBook(title: "Archive", hash: "backup-hash", filepath: "/fixture/backup.cbz"))
        try repo.reconcile(books: [book])
        let batch = try #require(try repo.createBatchFromPendingItems())
        var member = try #require(try repo.importReviewMembers(batchID: batch.id).first)
        member.search = ImportCandidateSearch(queries: ["Archive"], error: "No match")
        member.decision = .localOnly
        try repo.saveImportReviewMember(member)
        try confirm(repo, batchID: batch.id)
        try manager.dbQueue.write { db in
            try db.execute(sql: "UPDATE import_pipeline_batches SET stage='collectionAnalysis' WHERE id=?", arguments: [batch.id])
            try db.execute(sql: "UPDATE import_pipeline_batches SET stage='completed',status='completed' WHERE id=?", arguments: [batch.id])
        }
        let before = try repo.importReviewMembers(batchID: batch.id)
        let backups = LibraryBackupService(databaseManager: manager, appDataURL: root)
        let package = try backups.export(to: root.appendingPathComponent("history.nyaehbackup"))
        #expect(package.manifest.schemaVersion == LibraryBackupService.currentSchemaVersion)
        try manager.dbQueue.write { db in try LibraryConsistency.deleteBook(db, id: member.bookID) }
        #expect(try repo.importReviewMembers(batchID: batch.id).first?.isDeleted == true)
        _ = try backups.restore(from: package.packageURL)
        #expect(try repo.importReviewMembers(batchID: batch.id) == before)
        #expect(try repo.importLocalOnlyBookIDs() == [member.bookID])
    }

    private func confirm(_ repository: SQLiteImportPipelineRepository, batchID: Int64) throws {
        let rows = try repository.importReviewMembers(batchID: batchID)
        try repository.commitImportReview(batchID: batchID,
            expectedRevisions: Dictionary(uniqueKeysWithValues: rows.map { ($0.bookID, $0.revision) }))
    }

    private struct Fixture {
        let db: DatabaseQueue
        let books: SQLiteLibraryBookRepository
        let metadata: SQLiteGalleryMetadataRepository
        let tags: SQLiteTagRepository
        let pipeline: SQLiteImportPipelineRepository
        let hash = String(repeating: "a", count: 40)

        init() throws {
            db = try DatabaseQueue()
            try DatabaseMigrator.nyaeh.migrate(db)
            books = SQLiteLibraryBookRepository(dbQueue: db)
            metadata = SQLiteGalleryMetadataRepository(dbQueue: db)
            tags = SQLiteTagRepository(dbQueue: db)
            pipeline = SQLiteImportPipelineRepository(dbQueue: db)
        }

        func add(_ title: String, pages: Int? = nil) throws -> LibraryBook {
            try books.insert(LibraryBook(title: title, hash: hash, filepath: "/fixture/" + title + ".cbz", fileCount: pages, mtime: 1))
        }

        func start(_ books: [LibraryBook]) throws -> ImportPipelineBatch {
            try pipeline.reconcile(books: books)
            return try #require(try pipeline.createBatchFromPendingItems())
        }

        func candidate(_ id: Int64) -> ImportGalleryCandidate {
            let title = "Gallery \(id)"
            return ImportGalleryCandidate(id: "\(id)/token", title: title, url: URL(string: "https://e-hentai.org/g/\(id)/token/")!,
                    metadata: GalleryMetadata(hash: hash, galleryID: id, galleryToken: "token", title: title, status: .correct, tags: #"["artist:example"]"#),
                    evidence: ["filename"])
        }
    }
}
