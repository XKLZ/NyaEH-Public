import GRDB
import Testing
@testable import NyaEHCore

@MainActor
struct ReaderHandoffTests {
    private let db: DatabaseQueue
    private let progress: SQLiteBookReadingStateRepository
    private let book: LibraryBook
    private let store: CatalogStore

    init() throws {
        let db = try DatabaseQueue()
        try DatabaseMigrator.nyaeh.migrate(db)
        self.db = db
        let books = SQLiteLibraryBookRepository(dbQueue: db)
        progress = SQLiteBookReadingStateRepository(dbQueue: db)
        book = try books.insert(LibraryBook(title: "Reader", hash: "reader-handoff", filepath: "/qa/reader.cbz"))
        store = CatalogStore(service: BookLibraryService(
            bookRepository: books, metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db),
            readingStateRepository: progress, tagVisualAssetService: nil, tagTranslationUpdateService: nil, coverCache: nil
        ))
        store.refresh()
    }

    @Test func handoffFlushesLatestPageWithoutCountingAnOpen() async throws {
        let id = try #require(book.databaseID)
        store.saveReadingProgress(for: book, currentPageIndex: 11, totalPages: 100)
        store.saveReadingProgress(for: book, currentPageIndex: 31, totalPages: 100)
        let committed = await store.commitReadingProgressForHandoff(for: book)
        #expect(committed)
        #expect(try progress.fetch(bookID: id)?.currentPageIndex == 31)
        #expect(store.book(id: book.id)?.readCount == 0)
    }

    @Test func failedProgressPreventsReplacementAndRemainsRetryable() async throws {
        let id = try #require(book.databaseID)
        try await db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER fail_progress BEFORE INSERT ON book_reading_state
                BEGIN SELECT RAISE(ABORT, 'reader failure'); END
                """)
        }
        store.saveReadingProgress(for: book, currentPageIndex: 31, totalPages: 100)
        let failed = await store.commitReadingProgressForHandoff(for: book)
        #expect(!failed)
        #expect(store.loadError != nil)
        #expect(try progress.fetch(bookID: id) == nil)
        try await db.write { try $0.execute(sql: "DROP TRIGGER fail_progress") }
        let retried = await store.commitReadingProgressForHandoff(for: book)
        #expect(retried)
        #expect(try progress.fetch(bookID: id)?.currentPageIndex == 31)
    }

    @Test func unreadSupersedesPendingWriteAndKeepsHistory() async throws {
        let id = try #require(book.databaseID)
        store.recordRead(for: book)
        let opened = try #require(store.book(id: book.id)?.lastReadAt)
        store.saveReadingProgress(for: book, currentPageIndex: 30, totalPages: 100, forceCompleted: true)
        store.resetReadingProgress(for: book)
        #expect(store.readingState(for: book) == nil)
        _ = await store.commitReadingProgressForHandoff(for: book)
        #expect(try progress.fetch(bookID: id) == nil)
        #expect(store.readingState(for: book) == nil)
        #expect(store.book(id: book.id)?.readCount == 1)
        #expect(store.book(id: book.id)?.lastReadAt == opened)
    }

    @Test func failedResetRestoresTheDisplayedPageAndCompletion() async throws {
        let id = try #require(book.databaseID)
        store.saveReadingProgress(for: book, currentPageIndex: 94, totalPages: 100)
        let saved = await store.commitReadingProgressForHandoff(for: book)
        #expect(saved)
        let before = try #require(store.readingState(for: book))
        #expect(before.isCompleted)
        try await db.write { db in
            try db.execute(sql: """
                CREATE TRIGGER fail_reset BEFORE DELETE ON book_reading_state
                BEGIN SELECT RAISE(ABORT, 'reset failure'); END
                """)
        }
        store.resetReadingProgress(for: book)
        _ = await store.commitReadingProgressForHandoff(for: book)
        #expect(store.loadError != nil)
        #expect(store.readingState(for: book) == before)
        #expect(try progress.fetch(bookID: id) == before)
    }
}
