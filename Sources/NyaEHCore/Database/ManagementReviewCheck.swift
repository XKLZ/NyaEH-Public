import Foundation
import GRDB

/// Captured when the preview opens. Validate within the same GRDB transaction
/// as acceptance or dismissal, including changes made while waiting in the queue.
struct ManagementReviewCheck: Sendable {
    let fingerprint: String
    let reasons: [String]
    let proposed: [LibraryBook]
    let existing: [LibraryBook]
    var seriesName: String?
    var targetID: Int64?
    var orderedIDs: [Int64]?

    func validate(_ db: Database, series: Bool, id: Int64, target: Int64?) throws {
        let table = series ? "collection" : "version"
        let column = series ? "target_collection_id" : "target_version_group_id"
        let stale = LibraryDeletionError.staleRecommendation
        guard target == targetID else { throw stale }
        guard let row = try Row.fetchOne(db, sql: "SELECT * FROM \(table)_recommendations WHERE id = ? AND status = 'pending'", arguments: [id]),
              (row["fingerprint"] as String) == fingerprint,
              (row[column] as Int64?) == target else { throw stale }
        let raw: String = row["reasons"]
        let currentReasons = (try? JSONDecoder().decode([String].self, from: Data(raw.utf8))) ?? []
        let ids = try Int64.fetchAll(db, sql: """
            SELECT book_id FROM \(table)_recommendation_members WHERE recommendation_id = ? ORDER BY position
            """, arguments: [id])
        guard ids == proposed.compactMap(\.databaseID), currentReasons == reasons,
              try LibraryConsistency.recommendationIsValid(db, collection: series, kind: row["kind"], target: target,
                                                          bookIDs: ids, fingerprint: fingerprint) else { throw stale }
        if let target {
            if series {
                let name = try String.fetchOne(db, sql: "SELECT name FROM book_collections WHERE id = ?", arguments: [target])
                guard name == seriesName else { throw stale }
            }
            let predicate = series ? "collection_id = ? AND is_primary_version = 1" : "version_group_id = ?"
            let actualIDs = try Int64.fetchAll(db, sql: "SELECT id FROM library_books WHERE \(predicate)", arguments: [target])
            guard Set(actualIDs) == Set(existing.compactMap(\.databaseID)) else { throw stale }
        }
        for expected in proposed + existing {
            let actual = try SQLiteLibraryBookRepository.writableBook(expected.databaseID, in: db)
            guard Self.matches(actual, expected) else { throw stale }
        }
    }

    /// Reading and favorite actions do not affect the preview.
    private static func matches(_ actual: LibraryBook, _ expected: LibraryBook) -> Bool {
        var value = actual
        value.updatedAt = expected.updatedAt
        value.readCount = expected.readCount
        value.lastReadAt = expected.lastReadAt
        value.mark = expected.mark
        return value == expected
    }
}
