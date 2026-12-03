// A batch member outlives its live library record. Drafts only affect library metadata at confirmation.
import Foundation
import GRDB

enum ImportReviewStorageError: LocalizedError {
    case unavailable, stale, incomplete, sourceChanged, invalidCandidate

    var errorDescription: String? {
        switch self {
        case .unavailable: "Import review storage is unavailable."
        case .stale: "This import review has changed. Reload it and try again."
        case .incomplete: "Every remaining book needs a decision before confirming the batch."
        case .sourceChanged: "The source file changed or is unavailable. Rescan it before choosing a gallery."
        case .invalidCandidate: "The selected gallery needs a valid metadata preview."
        }
    }
}

extension SQLiteImportPipelineRepository {
    static func migrateReview(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS import_review_members (
                batch_id INTEGER NOT NULL REFERENCES import_pipeline_batches(id) ON DELETE CASCADE,
                book_id INTEGER NOT NULL, revision INTEGER NOT NULL DEFAULT 0,
                deleted INTEGER NOT NULL DEFAULT 0, decided INTEGER NOT NULL DEFAULT 0,
                source_path TEXT NOT NULL, member BLOB NOT NULL, PRIMARY KEY(batch_id, book_id)
            );
            CREATE INDEX IF NOT EXISTS idx_import_review_live_book ON import_review_members(book_id, deleted);
            CREATE TABLE IF NOT EXISTS book_gallery_bindings (
                book_id INTEGER PRIMARY KEY REFERENCES library_books(id) ON DELETE CASCADE,
                source_hash TEXT NOT NULL, kind TEXT NOT NULL, metadata BLOB
            );
            CREATE INDEX IF NOT EXISTS idx_book_gallery_hash ON book_gallery_bindings(source_hash);
            CREATE TABLE IF NOT EXISTS import_organization_history (
                id INTEGER PRIMARY KEY, batch_id INTEGER NOT NULL, book_id INTEGER NOT NULL,
                kind TEXT NOT NULL, outcome TEXT NOT NULL, recommendation_id INTEGER NOT NULL,
                target_id INTEGER, target_name TEXT, decided_at INTEGER NOT NULL,
                FOREIGN KEY(batch_id, book_id) REFERENCES import_review_members(batch_id, book_id) ON DELETE CASCADE
            );
            CREATE INDEX IF NOT EXISTS idx_import_org_member ON import_organization_history(batch_id, book_id, id);
            CREATE TRIGGER IF NOT EXISTS import_review_readiness AFTER UPDATE OF decided,deleted ON import_review_members
            WHEN (OLD.decided AND NOT OLD.deleted) <> (NEW.decided AND NOT NEW.deleted) BEGIN
                UPDATE import_pipeline_batches SET ready_count=MAX(0,ready_count +
                    (NEW.decided AND NOT NEW.deleted) - (OLD.decided AND NOT OLD.deleted))
                WHERE id=NEW.batch_id AND stage='metadata';
            END;
            CREATE TRIGGER IF NOT EXISTS import_review_delete_book BEFORE DELETE ON library_books BEGIN
                UPDATE import_review_members SET deleted = 1, revision = revision + 1 WHERE book_id = OLD.id AND deleted = 0;
            END;
            CREATE TRIGGER IF NOT EXISTS import_clear_replaced_binding AFTER UPDATE OF hash ON library_books
            WHEN OLD.hash <> NEW.hash COLLATE NOCASE BEGIN
                DELETE FROM book_gallery_bindings WHERE book_id = NEW.id;
            END;
            """)
        // Audit organization decisions inside the transaction which actually accepts/dismisses them.
        for kind in ["version", "collection"] {
            let target = kind == "version" ? "version_group_id" : "collection_id"
            let phase = kind == "version" ? "version" : "collection"
            let displayTable = kind == "version" ? "book_version_groups" : "book_collections"
            let displayName = kind == "version"
                ? "(SELECT primaryBook.title FROM library_books primaryBook WHERE primaryBook.version_group_id=g.id AND primaryBook.is_primary_version=1)"
                : "g.name"
            let historicalTarget = kind == "version" ? "NEW.target_version_group_id" : "NEW.target_collection_id"
            let resolvedTarget = "CASE WHEN NEW.status='accepted' THEN b.\(target) ELSE \(historicalTarget) END"
            let membership = kind == "version" ? "rm.book_id = b.id" : """
                (rm.book_id = b.id OR (b.version_group_id IS NOT NULL AND rm.book_id =
                    (SELECT p.id FROM library_books p WHERE p.version_group_id = b.version_group_id AND p.is_primary_version = 1)))
                """
            try db.execute(sql: """
                CREATE TRIGGER IF NOT EXISTS import_audit_\(kind) AFTER UPDATE OF status ON \(kind)_recommendations
                WHEN OLD.status = 'pending' AND NEW.status IN ('accepted','dismissed','stale') BEGIN
                    INSERT INTO import_organization_history(batch_id,book_id,kind,outcome,recommendation_id,target_id,target_name,decided_at)
                    SELECT h.batch_id,h.book_id,'\(kind)',NEW.status,NEW.id,\(resolvedTarget),\(displayName),NEW.updated_at
                    FROM import_review_members h JOIN import_pipeline_batches a ON a.id = h.batch_id
                    JOIN library_books b ON b.id = h.book_id LEFT JOIN \(displayTable) g ON g.id = \(resolvedTarget)
                    WHERE h.deleted = 0 AND a.status <> 'completed' AND a.stage IN ('\(phase)Analysis','\(phase)Review')
                      AND EXISTS(SELECT 1 FROM \(kind)_recommendation_members rm WHERE rm.recommendation_id = NEW.id AND \(membership));
                END;
                """)
            let next = kind == "version" ? "'collectionAnalysis','completed'" : "'completed'"
            // Persist the stage result even when this edition never received a recommendation.
            // Store the group/name now so a later rename, reassignment or deletion cannot rewrite history.
            try db.execute(sql: """
                CREATE TRIGGER IF NOT EXISTS import_outcome_\(kind) AFTER UPDATE OF stage ON import_pipeline_batches
                WHEN OLD.stage IN ('\(phase)Analysis','\(phase)Review') AND NEW.stage IN (\(next)) BEGIN
                    INSERT INTO import_organization_history(batch_id,book_id,kind,outcome,recommendation_id,target_id,target_name,decided_at)
                    SELECT h.batch_id,h.book_id,'\(kind)',CASE WHEN EXISTS (
                        SELECT 1 FROM import_organization_history e WHERE e.batch_id=h.batch_id AND e.book_id=h.book_id
                        AND e.kind='\(kind)' AND e.recommendation_id<>0
                    ) THEN 'finalMembership' ELSE 'noRecommendation' END,
                    0,b.\(target),\(displayName),NEW.updated_at
                    FROM import_review_members h JOIN library_books b ON b.id=h.book_id
                    LEFT JOIN \(displayTable) g ON g.id=b.\(target) WHERE h.batch_id=NEW.id AND h.deleted=0;
                END;
                """)
        }
        for id in try Int64.fetchAll(db, sql: "SELECT id FROM import_pipeline_batches") {
            try captureMembers(db, batchID: id, migrating: true)
        }
        // A partially processed v23 metadata batch remains in its original batch awaiting review.
        try db.execute(sql: """
            UPDATE import_pipeline_batches SET status='paused' WHERE stage='metadata' AND status='running';
            """)
    }

    static func captureMembers(_ db: Database, batchID: Int64, migrating: Bool) throws {
        let rows = try Row.fetchAll(db, sql: """
            SELECT b.*,i.stage AS item_stage,i.source_hash AS item_hash,i.metadata_source AS item_source,
                   i.source_mtime AS item_mtime,i.last_error_message AS item_error
            FROM import_pipeline_items i JOIN library_books b ON b.id=i.book_id
            WHERE i.batch_id=? ORDER BY i.id
            """, arguments: [batchID])
        for row in rows {
            var book = SQLiteLibraryBookRepository.book(from: row)
            guard let id = book.databaseID else { continue }
            let itemStage: String = row["item_stage"]
            let source: String? = row["item_source"]
            let error: String? = row["item_error"]
            if migrating {
                book.hash = row["item_hash"]
                book.mtime = row["item_mtime"]
            }
            var member = ImportReviewMember(batchID: batchID, bookID: id, book: book, bookAtImport: book)
            if migrating { member.events.append("Legacy batch: only surviving records are available.") }
            if itemStage == ImportPipelineItemStage.completedMetadataSkipped.rawValue {
                member.decision = .localOnly
            } else if source != nil && source != "skipped" || itemStage == ImportPipelineItemStage.versionAnalysisPending.rawValue {
                member.decision = migrating ? .legacyApplied : .existingMetadata
            }
            if migrating, let error, !error.isEmpty { member.events.append(error) }
            try db.execute(sql: """
                INSERT OR IGNORE INTO import_review_members(batch_id,book_id,source_path,member,decided) VALUES(?,?,?,?,?)
                """, arguments: [batchID, id, book.filepath, try JSONEncoder().encode(member), member.isReady])
        }
        try refreshDraftCounts(db, batchID: batchID)
    }

    static func refreshDraftCounts(_ db: Database, batchID: Int64) throws {
        try db.execute(sql: """
            UPDATE import_pipeline_batches SET ready_count=(
                SELECT COUNT(*) FROM import_review_members WHERE batch_id=? AND decided=1 AND deleted=0
            ) WHERE id=? AND stage='metadata'
            """, arguments: [batchID,batchID])
    }

    func importReviewHistory() throws -> [ImportPipelineBatch] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM import_pipeline_batches ORDER BY id DESC").map(Self.batch(from:))
        }
    }

    private static func member(from row: Row) throws -> ImportReviewMember {
        let payload: Data = row["member"]
        var member = try JSONDecoder().decode(ImportReviewMember.self, from: payload)
        member.revision = row["revision"]
        member.isDeleted = row["deleted"]
        return member
    }

    func importReviewMembers(batchID: Int64) throws -> [ImportReviewMember] {
        try dbQueue.read { db in
            let records = try Row.fetchAll(db, sql: """
                SELECT * FROM import_organization_history WHERE batch_id=? ORDER BY id
                """, arguments: [batchID])
            let history = Dictionary(grouping: records, by: { (row: Row) -> Int64 in row["book_id"] })
            return try Row.fetchAll(db, sql: "SELECT * FROM import_review_members WHERE batch_id=? ORDER BY book_id", arguments: [batchID]).map { row in
                var member = try Self.member(from: row)
                member.organizationHistory = history[member.bookID]?.map { event in
                    let id: Int64 = event["recommendation_id"]
                    return ImportOrganizationHistoryEvent(kind: event["kind"], outcome: event["outcome"],
                        recommendationID: id == 0 ? nil : id, targetID: event["target_id"],
                        targetName: event["target_name"], decidedAt: event["decided_at"])
                }
                return member
            }
        }
    }

    private static func editable(_ db: Database, batchID: Int64, bookID: Int64, revision: Int? = nil) throws -> ImportReviewMember {
        guard let row = try Row.fetchOne(db, sql: """
            SELECT m.* FROM import_review_members m JOIN import_pipeline_batches a ON a.id=m.batch_id
            WHERE m.batch_id=? AND m.book_id=? AND m.deleted=0 AND a.stage='metadata' AND a.status<>'completed'
            """, arguments: [batchID, bookID]),
              revision == nil || (row["revision"] as Int) == revision else { throw ImportReviewStorageError.stale }
        return try member(from: row)
    }

    private static func persist(_ member: ImportReviewMember, in db: Database) throws {
        try db.execute(sql: """
            UPDATE import_review_members SET member=?, source_path=?, revision=revision+1, decided=?
            WHERE batch_id=? AND book_id=? AND deleted=0 AND revision=?
            """, arguments: [try JSONEncoder().encode(member), member.book.filepath, member.isReady, member.batchID, member.bookID, member.revision])
        guard db.changesCount == 1 else { throw ImportReviewStorageError.stale }
    }

    @discardableResult
    func saveImportReviewMember(_ draft: ImportReviewMember) throws -> ImportReviewMember {
        try dbQueue.write { db in
            var member = draft
            let prior = try Self.editable(db, batchID: member.batchID, bookID: member.bookID, revision: member.revision)
            guard member.book == prior.book, member.bookAtImport == prior.bookAtImport else { throw ImportReviewStorageError.stale }
            if member.decision != .localOnly {
                let live = try SQLiteLibraryBookRepository.writableBook(member.bookID, in: db)
                guard Self.sameSource(member.book, live) && Self.readable(live) else { throw ImportReviewStorageError.sourceChanged }
            }
            if prior.decision.candidateID != nil, member.decision == prior.decision,
               prior.pageComparison != member.pageComparison || member.reviewCandidate?.metadataForCommit == nil {
                member.invalidateGalleryChoice()
            }
            switch member.decision {
            case .accepted(let id):
                // A later search can find alternatives without withdrawing a previously confirmed choice.
                guard member.search?.preselectedID == id ||
                    (prior.decision == member.decision && prior.confirmationSource == member.confirmationSource)
                else { throw ImportReviewStorageError.invalidCandidate }
                fallthrough
            case .selected:
                guard member.reviewCandidate?.metadataForCommit != nil else { throw ImportReviewStorageError.invalidCandidate }
                guard member.confirmationSource != .automaticBatch else { throw ImportReviewStorageError.invalidCandidate }
                if member.decision != prior.decision { member.confirmationSource = .individual }
            case .localOnly:
                if member.decision != prior.decision { member.confirmationSource = .individual }
            case .undecided: member.confirmationSource = nil
            case .existingMetadata, .legacyApplied:
                guard member.decision == prior.decision else { throw ImportReviewStorageError.invalidCandidate }
                member.confirmationSource = prior.confirmationSource
            }
            try Self.persist(member, in: db)
            member.revision += 1
            return member
        }
    }

    private static func sameArchive(_ lhs: LibraryBook, _ rhs: LibraryBook) -> Bool {
        lhs.hash.caseInsensitiveCompare(rhs.hash) == .orderedSame && lhs.mtime == rhs.mtime
            && lhs.filepath == rhs.filepath && lhs.bundleSize == rhs.bundleSize
    }

    private static func sameSource(_ lhs: LibraryBook, _ rhs: LibraryBook) -> Bool {
        sameArchive(lhs, rhs) && lhs.fileCount == rhs.fileCount
    }

    private static func readable(_ book: LibraryBook) -> Bool {
        book.exist && book.status != .missing && book.status != .broken
    }

    func prepareImportReviewRescan(batchID: Int64, bookID: Int64, revision: Int) throws -> ImportReviewMember {
        try dbQueue.write { db in
            var member = try Self.editable(db, batchID: batchID, bookID: bookID, revision: revision)
            let current = try SQLiteLibraryBookRepository.writableBook(bookID, in: db)
            guard Self.readable(current) else { throw ImportReviewStorageError.sourceChanged }
            if Self.sameSource(member.book, current),
               try String.fetchOne(db, sql: "SELECT stage FROM import_pipeline_items WHERE batch_id=? AND book_id=?", arguments: [batchID, bookID]) != ImportPipelineItemStage.sourceNeedsAttention.rawValue {
                return member
            }
            if !Self.sameSource(member.book, current) {
                if let previous = member.search { member.previousSearches.append(previous) }
                member.search = nil
                member.decision = .undecided
                member.confirmationSource = nil
                member.events.append("Source reviewed again · " + member.book.filepath + " → " + current.filepath)
                member.book = current
            }
            try Self.persist(member, in: db)
            try db.execute(sql: """
                UPDATE import_pipeline_items SET stage='metadataPending', source_hash=?, source_mtime=?, last_error_kind=NULL,
                    last_error_message=NULL, updated_at=? WHERE batch_id=? AND book_id=?
                """, arguments: [current.hash, current.mtime, Timestamp.nowMilliseconds(), batchID, bookID])
            member.revision += 1
            return member
        }
    }

    /// The old candidate and source identity remain in history until an explicit single-book rescan.
    static func reconcileReviewSource(_ db: Database, batchID: Int64, book: LibraryBook) throws -> Bool {
        guard let bookID = book.databaseID, let row = try Row.fetchOne(db, sql: """
            SELECT m.source_path,i.source_hash,i.source_mtime,i.stage AS work_stage,
                   l.hash AS live_hash,l.mtime AS live_mtime,l.filepath AS live_path,l.file_count AS live_pages,
                   l.bundle_size AS live_size,l.exist AS live_exists,l.status AS live_status,
                   json_extract(CAST(m.member AS TEXT),'$.book.fileCount') AS source_pages,
                   json_extract(CAST(m.member AS TEXT),'$.book.bundleSize') AS source_size
            FROM import_review_members m JOIN import_pipeline_batches a ON a.id=m.batch_id
            JOIN import_pipeline_items i ON i.book_id=m.book_id AND i.batch_id=m.batch_id
            JOIN library_books l ON l.id=m.book_id
            WHERE m.batch_id=? AND m.book_id=? AND m.deleted=0 AND a.stage='metadata' AND a.status<>'completed'
            """, arguments: [batchID, bookID]) else { return false }
        let sourceHash: String = row["source_hash"], sourcePath: String = row["source_path"]
        let sourceMtime: Int64? = row["source_mtime"]
        let liveHash: String = row["live_hash"], livePath: String = row["live_path"], liveStatus: String = row["live_status"]
        if sourceHash.caseInsensitiveCompare(liveHash) == .orderedSame, sourcePath == livePath,
           sourceMtime == (row["live_mtime"] as Int64?), (row["source_pages"] as Int?) == (row["live_pages"] as Int?),
           (row["source_size"] as Int64?) == (row["live_size"] as Int64?), row["live_exists"] as Bool,
           liveStatus != BookStatus.broken.rawValue && liveStatus != BookStatus.missing.rawValue { return true }
        let workStage: String = row["work_stage"]
        guard workStage != ImportPipelineItemStage.sourceNeedsAttention.rawValue else { return true }
        // Catalog may still contain the previous projection immediately after a rescan.
        let actual = try SQLiteLibraryBookRepository.writableBook(bookID, in: db)
        var member = try Self.editable(db, batchID: batchID, bookID: bookID)
        guard !Self.sameSource(member.book, actual) || !Self.readable(actual) else { return true }
        if Self.sameArchive(member.book, actual), Self.readable(actual), member.book.fileCount != actual.fileCount {
            if member.decision.candidateID != nil { member.invalidateGalleryChoice() }
            member.book.fileCount = actual.fileCount
            try Self.persist(member, in: db)
            return true
        }
        if let previous = member.search { member.previousSearches.append(previous) }
        member.search = nil
        member.decision = .undecided
        member.confirmationSource = nil
        member.events.append("Source changed or unavailable; previous choice invalidated.")
        try Self.persist(member, in: db)
        try db.execute(sql: """
            UPDATE import_pipeline_items SET stage='sourceNeedsAttention', last_error_kind='sourceChangedDuringBatch',
                last_error_message=?, updated_at=? WHERE batch_id=? AND book_id=?
            """, arguments: [ImportReviewStorageError.sourceChanged.localizedDescription, Timestamp.nowMilliseconds(), batchID, bookID])
        return true
    }

    /// Older saved drafts materialized explicit decisions only. Recount the active review once at launch.
    static func recoverDraftReadiness(_ db: Database) throws {
        let rows = try Row.fetchAll(db, sql: """
            SELECT m.* FROM import_review_members m JOIN import_pipeline_batches b ON b.id=m.batch_id
            WHERE b.stage='metadata' AND b.status<>'completed' AND m.deleted=0
            """)
        for row in rows {
            let member = try Self.member(from: row)
            if member.isReady != (row["decided"] as Bool) {
                try db.execute(sql: "UPDATE import_review_members SET decided=? WHERE batch_id=? AND book_id=?",
                               arguments: [member.isReady, member.batchID, member.bookID])
            }
        }
    }

    func importLocalOnlyBookIDs() throws -> Set<Int64> {
        try dbQueue.read { db in
            try Set(Int64.fetchAll(db, sql: """
                SELECT b.book_id FROM book_gallery_bindings b JOIN library_books l ON l.id=b.book_id
                WHERE b.kind='localOnly' AND b.source_hash=l.hash AND l.exist=1 AND l.status NOT IN ('missing','broken')
                """))
        }
    }

    func commitImportReview(batchID: Int64, expectedRevisions: [Int64: Int]) throws {
        try dbQueue.write { db in
            guard let batch = try Row.fetchOne(db, sql: "SELECT * FROM import_pipeline_batches WHERE id=?", arguments: [batchID]) else { throw ImportReviewStorageError.stale }
            guard (batch["stage"] as String) == ImportPipelineBatchStage.metadata.rawValue else { return }
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM import_review_members WHERE batch_id=? ORDER BY book_id", arguments: [batchID])
            guard rows.count == expectedRevisions.count else { throw ImportReviewStorageError.stale }
            let now = Timestamp.nowMilliseconds()
            var ready = 0
            for row in rows {
                try Task.checkCancellation()
                var member = try Self.member(from: row)
                guard expectedRevisions[member.bookID] == member.revision else { throw ImportReviewStorageError.stale }
                if member.isDeleted { continue }
                guard member.isReady else { throw ImportReviewStorageError.incomplete }
                if let candidate = member.automaticCandidate {
                    member.decision = .accepted(candidate.id)
                    member.confirmationSource = .automaticBatch
                    try Self.persist(member, in: db)
                }
                var current = try SQLiteLibraryBookRepository.writableBook(member.bookID, in: db)
                let source: ImportMetadataSource
                switch member.decision {
                case .accepted(let id), .selected(let id):
                    guard Self.sameSource(current, member.book), Self.readable(current) else { throw ImportReviewStorageError.sourceChanged }
                    guard let candidate = member.reviewCandidate, candidate.id == id,
                          var metadata = candidate.metadataForCommit else { throw ImportReviewStorageError.invalidCandidate }
                    metadata.hash = current.hash
                    try SQLiteGalleryMetadataRepository.bind(metadata, to: current, kind: "gallery", in: db)
                    current.applyImportMetadata(metadata)
                    try SQLiteLibraryBookRepository.writeMetadata(current, in: db)
                    try SQLiteTagRepository.rebuildTags(forBookID: member.bookID, tagsJSON: current.tags, in: db)
                    if candidate.evidence.contains("manualURL") || candidate.evidence.contains("webinfoURL") {
                        source = .galleryURL
                    } else if candidate.evidence.contains("localCache") {
                        source = .localCache
                    } else if candidate.evidence.contains("sha1") {
                        source = .hashSearch
                    } else {
                        source = .keywordSearch
                    }
                case .localOnly:
                    // File disappearance may be acknowledged explicitly, but a replacement must be reviewed first.
                    guard Self.sameSource(current, member.book) else { throw ImportReviewStorageError.sourceChanged }
                    if current.status != .correct {
                        try SQLiteGalleryMetadataRepository.bind(nil, to: current, kind: "localOnly", in: db)
                    }
                    source = .skipped
                case .legacyApplied, .existingMetadata:
                    guard Self.sameSource(current, member.book), current.status == .correct else { throw ImportReviewStorageError.sourceChanged }
                    let storedSource = try String.fetchOne(db, sql: "SELECT metadata_source FROM import_pipeline_items WHERE batch_id=? AND book_id=?", arguments: [batchID, member.bookID])
                    source = storedSource.flatMap(ImportMetadataSource.init(rawValue:)) ?? .manual
                case .undecided: throw ImportReviewStorageError.incomplete
                }
                try db.execute(sql: """
                    UPDATE import_pipeline_items SET stage='versionAnalysisPending',metadata_source=?,
                        last_error_kind=NULL,last_error_message=NULL,retry_after=NULL,updated_at=? WHERE batch_id=? AND book_id=?
                    """, arguments: [source.rawValue, now, batchID, member.bookID])
                guard db.changesCount == 1 else { throw ImportReviewStorageError.stale }
                ready += 1
            }
            try Task.checkCancellation()
            try db.execute(sql: """
                UPDATE import_pipeline_batches SET stage='versionAnalysis',status='running',ready_count=?,review_count=0,
                    deferred_count=0,failed_count=0,pause_reason=NULL,updated_at=? WHERE id=?
                """, arguments: [ready, now, batchID])
        }
    }
}

extension LibraryBook {
    mutating func applyImportMetadata(_ metadata: GalleryMetadata) {
        if let newTitle = metadata.title, !newTitle.isEmpty { title = newTitle }
        titleJpn = metadata.titleJpn
        rating = metadata.rating
        tags = metadata.tags
        pages = metadata.pages
        posted = metadata.posted
        filesize = metadata.filesize
        category = metadata.category
        url = metadata.url
        status = .correct
    }
}

private extension ImportReviewMember {
    mutating func invalidateGalleryChoice() {
        decision = .undecided
        confirmationSource = nil
        search?.preselectedID = nil
    }
}
