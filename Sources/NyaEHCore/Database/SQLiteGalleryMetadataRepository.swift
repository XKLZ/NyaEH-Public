// 本文件实现 gallery_metadata 缓存读写，外部元数据按代表 hash 与本地书籍关联。

import Foundation
import GRDB

final class SQLiteGalleryMetadataRepository: GalleryMetadataRepository {
    private let dbQueue: any DatabaseWriter

    init(dbQueue: any DatabaseWriter) {
        self.dbQueue = dbQueue
    }

    func fetch(hash: String) throws -> GalleryMetadata? {
        try dbQueue.read { db in
            let row = try Row.fetchOne(
                db,
                sql: """
                    SELECT hash, gallery_id, gallery_token, title, title_jpn, status,
                           rating, tags, pages, posted, filesize, category, url,
                           created_at, updated_at
                    FROM gallery_metadata
                    WHERE hash = ?
                    """,
                arguments: [hash]
            )
            return row.map(Self.metadata(from:))
        }
    }

    func upsert(_ metadata: GalleryMetadata) throws -> GalleryMetadata {
        try dbQueue.write { db in try Self.upsert(metadata, in: db) }
    }

    static func upsert(_ metadata: GalleryMetadata, in db: Database) throws -> GalleryMetadata {
        var saved = metadata
        saved.updatedAt = Timestamp.nowMilliseconds()

        try db.execute(
            sql: """
                INSERT INTO gallery_metadata (
                    hash, gallery_id, gallery_token, title, title_jpn, status,
                    rating, tags, pages, posted, filesize, category, url,
                    created_at, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(hash) DO UPDATE SET
                    gallery_id = excluded.gallery_id,
                    gallery_token = excluded.gallery_token,
                    title = excluded.title,
                    title_jpn = excluded.title_jpn,
                    status = excluded.status,
                    rating = excluded.rating,
                    tags = excluded.tags,
                    pages = excluded.pages,
                    posted = excluded.posted,
                    filesize = excluded.filesize,
                    category = excluded.category,
                    url = excluded.url,
                    updated_at = excluded.updated_at
                """,
            arguments: [
                saved.hash,
                saved.galleryID,
                saved.galleryToken,
                saved.title,
                saved.titleJpn,
                saved.status.rawValue,
                saved.rating,
                saved.tags,
                saved.pages,
                saved.posted,
                saved.filesize,
                saved.category,
                saved.url,
                saved.createdAt,
                saved.updatedAt
            ]
        )

        return saved
    }

    func fetch(for book: LibraryBook) throws -> GalleryMetadata? {
        try dbQueue.read { db in
            if let bound = try Row.fetchOne(db, sql: "SELECT metadata FROM book_gallery_bindings WHERE book_id = ? AND source_hash = ?", arguments: [book.databaseID, book.hash]) {
                let data: Data? = bound["metadata"]
                return try data.map { try JSONDecoder().decode(GalleryMetadata.self, from: $0) }
            }
            let candidates = try Self.candidates(hash: book.hash, in: db)
            if candidates.count > 1 {
                return candidates.first { $0.url != nil && $0.url == book.url }
            }
            if let candidate = candidates.first { return candidate }
            return try Row.fetchOne(db, sql: "SELECT * FROM gallery_metadata WHERE hash = ?", arguments: [book.hash]).map(Self.metadata(from:))
        }
    }

    func candidates(hash: String) throws -> [GalleryMetadata] {
        try dbQueue.read { db in try Self.candidates(hash: hash, in: db) }
    }

    private static func candidates(hash: String, in db: Database) throws -> [GalleryMetadata] {
        let rows = try Data.fetchAll(db, sql: """
            SELECT metadata FROM book_gallery_bindings WHERE source_hash = ? AND metadata IS NOT NULL ORDER BY book_id
            """, arguments: [hash])
        var matches = try rows.map { try JSONDecoder().decode(GalleryMetadata.self, from: $0) }
        if let row = try Row.fetchOne(db, sql: "SELECT * FROM gallery_metadata WHERE hash = ?", arguments: [hash]) {
            matches.append(Self.metadata(from: row))
        }
        var seen = Set<String>()
        return matches.filter { metadata in
            guard metadata.status == .correct else { return false }
            let key: String
            if let gid = metadata.galleryID, let token = metadata.galleryToken {
                key = "\(gid)/\(token)"
            } else {
                key = metadata.url ?? metadata.title ?? ""
            }
            return seen.insert(key).inserted
        }
    }

    func bind(_ metadata: GalleryMetadata, to book: LibraryBook) throws -> GalleryMetadata {
        try dbQueue.write { db in
            let current = try SQLiteLibraryBookRepository.writableBook(book.databaseID, in: db)
            guard current.hash == book.hash, current.mtime == book.mtime else { throw ImportReviewStorageError.sourceChanged }
            try Self.bind(metadata, to: current, kind: "gallery", in: db)
            return metadata
        }
    }

    static func bind(_ metadata: GalleryMetadata?, to book: LibraryBook, kind: String, in db: Database) throws {
        let data = try metadata.map { try JSONEncoder().encode($0) }
        try db.execute(sql: """
            INSERT INTO book_gallery_bindings(book_id, source_hash, kind, metadata) VALUES (?, ?, ?, ?)
            ON CONFLICT(book_id) DO UPDATE SET source_hash = excluded.source_hash, kind = excluded.kind, metadata = excluded.metadata
            """, arguments: [book.databaseID, book.hash, kind, data])
        let shared = try Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM library_books WHERE hash = ? AND id <> ?)", arguments: [book.hash, book.databaseID]) ?? false
        if !shared {
            if let metadata {
                _ = try upsert(metadata, in: db)
            } else if kind == "cleared" {
                try db.execute(sql: "DELETE FROM gallery_metadata WHERE hash = ?", arguments: [book.hash])
            }
        }
    }

    func clear(for book: LibraryBook) throws {
        try dbQueue.write { db in
            let current = try SQLiteLibraryBookRepository.writableBook(book.databaseID, in: db)
            guard current.hash == book.hash, current.mtime == book.mtime else { throw ImportReviewStorageError.sourceChanged }
            try Self.bind(nil, to: current, kind: "cleared", in: db)
            // Clearing is an explicit request to put this edition back into the inbox.
            try db.execute(sql: """
                DELETE FROM import_pipeline_items WHERE book_id = ? AND stage IN ('completed','completedMetadataSkipped')
                """, arguments: [book.databaseID])
        }
    }

    func delete(hash: String) throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM gallery_metadata WHERE hash = ?", arguments: [hash])
        }
    }

    static func metadata(from row: Row) -> GalleryMetadata {
        GalleryMetadata(
            hash: row["hash"],
            galleryID: row["gallery_id"],
            galleryToken: row["gallery_token"],
            title: row["title"],
            titleJpn: row["title_jpn"],
            status: BookStatus(rawValue: row["status"]) ?? .unscanned,
            rating: row["rating"],
            tags: row["tags"],
            pages: row["pages"],
            posted: row["posted"],
            filesize: row["filesize"],
            category: row["category"],
            url: row["url"],
            createdAt: row["created_at"],
            updatedAt: row["updated_at"]
        )
    }
}
