import Foundation
import GRDB

struct LibraryFileLink: Equatable, Codable, Sendable {
    let id: Int64
    let path: String
    let size: Int64?
    let modified: Int64?
    var busy: Bool
}

extension SQLiteLibraryBookRepository {
    func fileLinks() throws -> [String: LibraryFileLink] {
        try dbQueue.read { db in
            let busy = try Set(Int64.fetchAll(db, sql: """
                SELECT book_id FROM library_deletion_operations
                UNION SELECT i.book_id FROM import_pipeline_items i
                    JOIN import_pipeline_batches b ON i.batch_id = b.id WHERE b.status <> 'completed'
                """))
            var output = [String: LibraryFileLink]()
            for row in try Row.fetchAll(db, sql: "SELECT id, filepath, bundle_size, mtime FROM library_books") {
                let id: Int64 = row["id"]
                let path: String = row["filepath"]
                guard output[path] == nil else { throw LibraryFileIssue.conflict }
                output[path] = .init(id: id, path: path, size: row["bundle_size"], modified: row["mtime"], busy: busy.contains(id))
            }
            return output
        }
    }

    /// One transaction per physical rename or Trash operation, including all descendants.
    func syncFiles(_ op: LibraryFileOperation, links: [LibraryFileLink], removeRecords: Bool) throws {
        guard let source = op.input?.source, !links.isEmpty else { return }
        try dbQueue.write { db in
            for link in links {
                let row = try Row.fetchOne(db, sql: "SELECT filepath, cover_path FROM library_books WHERE id = ?", arguments: [link.id])
                if row == nil, op.action == .trash, removeRecords { continue }
                guard let row else { throw LibraryFileIssue.changed }
                let path: String = row["filepath"]
                let target = FilePath.replacing(link.path, source, op.target)
                if op.action == .move && path == target { continue }
                guard path == link.path else { throw LibraryFileIssue.changed }
                let now = Timestamp.nowMilliseconds()
                switch op.action {
                case .move:
                    try db.execute(sql: "UPDATE library_books SET filepath = ?, updated_at = ? WHERE id = ?",
                                   arguments: [target, now, link.id])
                case .trash where !removeRecords:
                    try db.execute(sql: "UPDATE library_books SET status = ?, exist = 0, updated_at = ? WHERE id = ?",
                                   arguments: [BookStatus.missing.rawValue, now, link.id])
                case .trash:
                    try db.execute(sql: """
                        INSERT INTO library_deletion_operations(book_id, source_path, cover_path, stage, updated_at)
                        VALUES (?, ?, ?, 'cleanupPending', ?)
                        """, arguments: [link.id, path, row["cover_path"] as String?, now])
                    try LibraryConsistency.deleteBook(db, id: link.id)
                default: throw LibraryFileIssue.unsafe
                }
            }
        }
    }
}
