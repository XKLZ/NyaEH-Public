import Foundation
import GRDB
import Synchronization

/// Ordinary executions are identified by UUID. Smart import is written exclusively by the batch transaction.
final class SQLiteTaskRunRepository: Sendable {
    private let storage: Mutex<(any DatabaseWriter)?>

    init(dbQueue: (any DatabaseWriter)? = nil) {
        storage = Mutex(dbQueue)
    }

    private func database() throws -> any DatabaseWriter {
        try storage.withLock { writer in
            if let writer { return writer }
            // A service with in-memory book repositories still has its own isolated task center.
            let queue = try DatabaseQueue()
            try DatabaseMigrator.nyaeh.migrate(queue)
            writer = queue
            return queue
        }
    }

    func begin(kind: LibraryTaskKind, detail: String? = nil) throws -> LibraryTaskRun {
        guard kind != .importPipeline, kind != .lastFailure else {
            throw NyaEHError.databaseInvariantViolation("Invalid ordinary task kind: " + kind.rawValue)
        }
        let id = UUID().uuidString
        let now = Timestamp.nowMilliseconds()
        try database().write { db in
            try db.execute(sql: """
                INSERT INTO task_center_runs(id,kind,state,started_at,updated_at,detail)
                VALUES(?,?,'running',?,?,?)
                """, arguments: [id, kind.rawValue, now, now, detail])
        }
        return LibraryTaskRun(id: id, kind: kind, state: .running, startedAt: now, updatedAt: now, detail: detail)
    }

    func update(id: String, state: TaskRunState, detail: String?, fractionCompleted: Double?) throws {
        let fraction = fractionCompleted.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        let now = Timestamp.nowMilliseconds()
        try database().write { db in
            // A delayed callback cannot reopen a finished run or mutate an import-owned card.
            try db.execute(sql: """
                UPDATE task_center_runs SET state=?, updated_at=?, ended_at=?, detail=?, fraction=?
                WHERE id=? AND batch_id IS NULL AND ended_at IS NULL
                """, arguments: [state.rawValue, now, state.isTerminal ? now : nil, detail, fraction, id])
        }
    }

    func recover() throws {
        let now = Timestamp.nowMilliseconds()
        try database().write { db in
            try db.execute(sql: """
                UPDATE task_center_runs SET state='interrupted', updated_at=?, ended_at=?
                WHERE batch_id IS NULL AND ended_at IS NULL
                """, arguments: [now, now])
        }
    }

    func runs() throws -> [LibraryTaskRun] {
        try database().read { db in
            try Row.fetchAll(db, sql: """
                SELECT r.*, b.stage, b.ready_count, b.total_count, b.deleted_count, b.review_count
                FROM task_center_runs r LEFT JOIN import_pipeline_batches b ON b.id=r.batch_id
                ORDER BY (r.ended_at IS NULL) DESC, COALESCE(r.ended_at,r.updated_at) DESC, r.rowid DESC
                """).compactMap { row in
                guard let kind = LibraryTaskKind(rawValue: row["kind"]) else { return nil }
                let stage = (row["stage"] as String?).flatMap(ImportPipelineBatchStage.init(rawValue:))
                let liveTotal = (row["total_count"] as Int?).map { max(0, $0 - (row["deleted_count"] as Int? ?? 0)) }
                let total = (row["final_batch_count"] as Int?) ?? liveTotal
                let completed: Int? = switch stage {
                case .completed: total
                case .metadata: row["ready_count"]
                default: nil
                }
                var fraction: Double? = row["fraction"]
                if let completed, let total, total > 0 { fraction = min(1, Double(completed) / Double(total)) }
                return LibraryTaskRun(
                    id: row["id"], kind: kind, state: TaskRunState(rawValue: row["state"]) ?? .unknown,
                    startedAt: row["started_at"], updatedAt: row["updated_at"], endedAt: row["ended_at"],
                    detail: row["detail"], fractionCompleted: fraction, batchID: row["batch_id"], batchStage: stage,
                    completedCount: completed, totalCount: total,
                    pendingReviewCount: stage == .versionReview || stage == .collectionReview ? row["review_count"] : nil)
            }
        }
    }

    static func migrate(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS task_center_runs (
                id TEXT PRIMARY KEY NOT NULL, kind TEXT NOT NULL, state TEXT NOT NULL,
                started_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, ended_at INTEGER,
                detail TEXT, fraction REAL, final_batch_count INTEGER,
                batch_id INTEGER UNIQUE REFERENCES import_pipeline_batches(id) ON DELETE CASCADE
            );
            CREATE INDEX IF NOT EXISTS idx_task_center_ended ON task_center_runs(ended_at DESC);
            """)
        for operation in ["INSERT", "UPDATE OF ended_at"] {
            let name = operation == "INSERT" ? "insert" : "update"
            try db.execute(sql: """
                CREATE TRIGGER IF NOT EXISTS task_center_retain_\(name) AFTER \(operation) ON task_center_runs
                WHEN NEW.ended_at IS NOT NULL BEGIN
                    DELETE FROM task_center_runs WHERE rowid IN (
                        SELECT rowid FROM task_center_runs WHERE ended_at IS NOT NULL
                        ORDER BY ended_at DESC, rowid DESC LIMIT -1 OFFSET 50
                    );
                END;
                """)
        }
        let columns = "id,kind,state,started_at,updated_at,ended_at,detail,batch_id,final_batch_count"
        func batchValues(_ source: String) -> String {
            """
            'import-' || \(source).id, 'importPipeline',
            CASE WHEN \(source).status IN ('running','waitingForReview','paused','completed') THEN \(source).status ELSE 'unknown' END,
            COALESCE(\(source).started_at,\(source).created_at), \(source).updated_at,
            CASE WHEN \(source).status='completed' THEN COALESCE(\(source).completed_at,\(source).updated_at) ELSE \(source).completed_at END,
            \(source).pause_reason, \(source).id,
            CASE WHEN \(source).status='completed' THEN MAX(0,\(source).total_count - \(source).deleted_count) END
            """
        }
        let upsert = """
            INSERT INTO task_center_runs(\(columns)) VALUES (\(batchValues("NEW")))
            ON CONFLICT(id) DO UPDATE SET state=excluded.state, started_at=excluded.started_at,
                updated_at=excluded.updated_at, ended_at=excluded.ended_at, detail=excluded.detail,
                final_batch_count=excluded.final_batch_count;
            """
        try db.execute(sql: """
            CREATE TRIGGER IF NOT EXISTS task_center_batch_insert AFTER INSERT ON import_pipeline_batches BEGIN
                \(upsert)
            END;
            CREATE TRIGGER IF NOT EXISTS task_center_batch_update
            AFTER UPDATE OF status,stage,started_at,completed_at,pause_reason ON import_pipeline_batches
            WHEN NEW.status IS NOT OLD.status OR NEW.stage IS NOT OLD.stage OR NEW.started_at IS NOT OLD.started_at
                OR NEW.completed_at IS NOT OLD.completed_at OR NEW.pause_reason IS NOT OLD.pause_reason BEGIN
                \(upsert)
            END;
            INSERT OR IGNORE INTO task_center_runs(\(columns)) SELECT \(batchValues("b")) FROM import_pipeline_batches b
            WHERE b.status <> 'completed' OR b.id IN (
                SELECT id FROM import_pipeline_batches WHERE status='completed'
                ORDER BY COALESCE(completed_at,updated_at) DESC,id DESC LIMIT 50
            ) ORDER BY b.id;
            """)
    }
}
