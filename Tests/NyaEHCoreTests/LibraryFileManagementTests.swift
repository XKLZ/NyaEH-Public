import Foundation
import GRDB
import Synchronization
import SwiftUI
import Testing
import ZIPFoundation
@testable import NyaEHCore

@Suite("Physical library management", .serialized)
struct LibraryFileManagementTests {
    private struct TestTrash: LibrarySourceTrashing {
        let base: URL
        let fail: Bool
        func identity(at url: URL) throws -> String? { nil }
        func trash(_ url: URL) throws {
            if fail { throw LibraryFileIssue.access }
            guard FilePath.inside(url.path, base.path) else { throw LibraryFileIssue.unsafe }
            try FileManager.default.moveItem(at: url, to: base.appendingPathComponent("SimulatedTrash"))
        }
    }

    private struct Fixture {
        let base: URL
        let root: URL
        let db: DatabaseQueue
        let repo: SQLiteLibraryBookRepository
        let service: LibraryFileService
        let cache: CoverCacheService

        init(failTrash: Bool = false) throws {
            base = TestRunResources.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                .resolvingSymlinksInPath()
            root = base.appendingPathComponent("Library", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            db = try DatabaseQueue()
            try DatabaseMigrator.nyaeh.migrate(db)
            repo = SQLiteLibraryBookRepository(dbQueue: db)
            cache = CoverCacheService(rootDirectory: base.appendingPathComponent("Covers", isDirectory: true))
            let library = BookLibraryService(bookRepository: repo,
                metadataRepository: SQLiteGalleryMetadataRepository(dbQueue: db), tagVisualAssetService: nil,
                tagTranslationUpdateService: nil, coverCache: cache, sourceTrash: TestTrash(base: base, fail: failTrash))
            service = .init(library: library, journalDirectory: base)
        }

        func plan() throws -> LibraryFileOperationPlan { try LibraryFileDisk.openRoot(root) }
        func node(_ name: String) throws -> LibraryFileEntry { try LibraryFileDisk.entry(path(name)) }
        func path(_ name: String) -> String { root.appendingPathComponent(name).path }
        @discardableResult func archive(_ name: String) throws -> URL {
            let url = root.appendingPathComponent(name).standardizedFileURL
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let archive = try Archive(url: url, accessMode: .create)
            let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
            try archive.addEntry(with: "001.png", type: .file, uncompressedSize: Int64(png.count)) { position, size in
                png.subdata(in: Int(position)..<Int(position) + size)
            }
            return url
        }
        func scan() throws {
            _ = try LibraryScannerService(repository: repo, coverCache: cache).scan(rootURL: root)
        }
        func run(_ review: LibraryFileReview, remove: Bool = false, confirmed: Bool = false) throws {
            try service.execute(review, root: root, removeRecords: remove, trashConfirmed: confirmed) { _ in }
        }
    }

    @Test func previewCreateMoveRenameAndCommit() throws {
        let f = try Fixture()
        try f.archive("book.cbz")
        try f.archive("second.zip")
        try f.scan()
        let book = try #require(try f.repo.fetchByFilepath(f.path("book.cbz")))
        let read = try f.service.library.recordRead(for: book)
        var draft = try f.plan()
        try draft.create("Shelf", in: f.root.path)
        try draft.move(f.node("book.cbz"), to: f.path("Shelf/book.cbz"))
        try draft.move(f.node("second.zip"), to: f.path("Shelf/second.zip"))
        let first = try #require(draft.operations.first { $0.target == f.path("Shelf/book.cbz") })
        try draft.move(first.preview, to: f.path("Shelf/Renamed.cbz"))
        let projected = try LibraryFileDisk.list(draft, directory: f.path("Shelf"), hidden: false)
        #expect(projected.map(\.name) == ["Renamed.cbz", "second.zip"])
        #expect(!FileManager.default.fileExists(atPath: f.path("Shelf")))
        let review = try f.service.review(draft, root: f.root)
        #expect(throws: LibraryFileIssue.busy) { try review.checkReaders([book.filepath]) }
        try f.run(review)
        let result = try #require(try f.repo.fetchByFilepath(f.path("Shelf/Renamed.cbz")))
        #expect(result.databaseID == book.databaseID)
        #expect(result.readCount == read.readCount)
        #expect(result.lastReadAt == read.lastReadAt)
        #expect(result.coverPath == book.coverPath)
        #expect(try f.repo.fetchAll().count == 2)
        #expect(try f.service.pending() == nil)
        #expect(!FileManager.default.fileExists(atPath: book.filepath))
    }

    @Test func copyOnlyNewArchives() throws {
        let f = try Fixture()
        try f.archive("untouched.zip")
        let original = try f.archive("../FromFinder/Sub/Book.CBZ")
        let external = f.base.appendingPathComponent("FromFinder", isDirectory: true)
        try FileManager.default.createDirectory(at: external.appendingPathComponent("Empty"), withIntermediateDirectories: true)
        try Data().write(to: external.appendingPathComponent("Notes.txt"))
        try Data().write(to: external.appendingPathComponent(".secret.zip"))
        var draft = try f.plan()
        try LibraryFileDisk.addExternal([external], to: draft.root, plan: &draft)
        #expect(draft.operations.count == 3)
        #expect(Set(draft.skipped.map(FilePath.name)) == ["Empty", "Notes.txt", ".secret.zip"])
        let summary = try f.service.review(draft, root: f.root)
        try f.run(summary)
        let books = try f.repo.fetchAll()
        #expect(books.count == 1)
        let book = try #require(books.first)
        #expect(book.filepath == f.path("FromFinder/Sub/Book.CBZ"))
        #expect(book.fileCount == 1)
        #expect(book.coverPath != nil)
        #expect(try Data(contentsOf: original) == Data(contentsOf: URL(fileURLWithPath: book.filepath)))
        #expect(!FileManager.default.fileExists(atPath: f.path("FromFinder/Empty")))
        #expect(try f.db.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM import_pipeline_batches") } == 0)
    }

    @Test func directoryMoveIncludesExtrasAndBlocksTrash() throws {
        let f = try Fixture()
        try f.archive("Mixed/One.zip")
        try f.archive("Mixed/Sub/Two.cbz")
        try Data("notes".utf8).write(to: f.root.appendingPathComponent("Mixed/README"))
        try f.scan()
        var draft = try f.plan()
        try draft.trash(f.node("Mixed"))
        #expect(throws: LibraryFileIssue.protectedFolder) { try f.service.review(draft, root: f.root) }
        draft = try f.plan()
        try draft.move(f.node("Mixed"), to: f.path("Moved"))
        let review = try f.service.review(draft, root: f.root)
        #expect(review.plan.operations[0].extras.map(\.name) == ["README"])
        try f.run(review)
        #expect(try Set(f.repo.fetchAll().map(\.filepath)) == [f.path("Moved/One.zip"), f.path("Moved/Sub/Two.cbz")])
        #expect(FileManager.default.fileExists(atPath: f.path("Moved/README")))
    }

    @Test(arguments: [false, true])
    func trashNeedsSeparateConfirmation(remove: Bool) throws {
        let f = try Fixture()
        try f.archive("Books/One.zip")
        try f.archive("Books/Two.zip")
        try f.scan()
        var draft = try f.plan()
        try draft.trash(f.node("Books"))
        let review = try f.service.review(draft, root: f.root)
        #expect(throws: LibraryFileIssue.unsafe) { try f.run(review, remove: remove) }
        #expect(try f.repo.fetchAll().count == 2)
        try f.run(review, remove: remove, confirmed: true)
        let remaining = try f.repo.fetchAll()
        #expect(remaining.count == (remove ? 0 : 2))
        #expect(remaining.allSatisfy { !$0.exist && $0.status == .missing })
        #expect(FileManager.default.fileExists(atPath: f.base.appendingPathComponent("SimulatedTrash/One.zip").path))
        #expect(try f.repo.deletionOperations().isEmpty)
    }

    @Test func failedTrashNeverFallsBackToUnlink() throws {
        let f = try Fixture(failTrash: true)
        let url = try f.archive("One.zip")
        try f.scan()
        var plan = try f.plan()
        try plan.trash(f.node("One.zip"))
        let review = try f.service.review(plan, root: f.root)
        #expect(throws: LibraryFileIssue.access) { try f.run(review, remove: true, confirmed: true) }
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try f.repo.fetchByFilepath(url.path)?.exist == true)
        #expect(try f.service.pending() == nil)
    }

    @Test func conflictAndReplacedSource() throws {
        let f = try Fixture()
        try f.archive("A.zip")
        try f.archive("B.zip")
        try f.archive("B (2).zip")
        var plan = try f.plan()
        try plan.move(f.node("A.zip"), to: f.path("B.zip"))
        let preview = try LibraryFileDisk.list(plan, directory: f.root.path, hidden: false)
        #expect(preview.filter(\.conflict).map(\.name) == ["B.zip"])
        let review = try f.service.review(plan, root: f.root)
        #expect(throws: LibraryFileIssue.conflict) { try f.run(review) }
        try plan.keepBoth(try #require(review.conflicts.first), occupied: review.occupied)
        #expect(plan.operations[0].target == f.path("B (3).zip"))
        let safe = try f.service.review(plan, root: f.root)
        try Data("substitute".utf8).write(to: f.root.appendingPathComponent("A.zip"), options: .atomic)
        #expect(throws: LibraryFileIssue.changed) { try f.run(safe) }
        #expect(!FileManager.default.fileExists(atPath: f.path("B (3).zip")))
    }

    @Test func boundaryGuardsAndLateConflict() throws {
        let f = try Fixture()
        try f.archive("One.zip")
        let link = f.root.appendingPathComponent("escape")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.base)
        var draft = try f.plan()
        #expect(throws: LibraryFileIssue.unsafe) { try draft.create("../bad", in: f.root.path) }
        #expect(throws: LibraryFileIssue.unsafe) { try draft.trash(f.node("escape")) }
        try draft.move(f.node("One.zip"), to: f.path("escape/One.zip"))
        #expect(throws: LibraryFileIssue.unsafe) { try f.service.review(draft, root: f.root) }
        draft = try f.plan()
        try draft.move(f.node("One.zip"), to: f.path("New.zip"))
        let review = try f.service.review(draft, root: f.root)
        try Data("preserve".utf8).write(to: f.root.appendingPathComponent("New.zip"))
        #expect(throws: LibraryFileIssue.changed) { try f.run(review) }
        #expect(throws: LibraryFileIssue.conflict) { try LibraryFileDisk.publish(draft.operations[0], in: draft) }
        #expect(try Data(contentsOf: f.root.appendingPathComponent("New.zip")) == Data("preserve".utf8))
    }

    @Test func matchingExternalFoldersRemainSeparate() throws {
        let f = try Fixture()
        let a = try f.archive("../A/Series/One.zip").deletingLastPathComponent()
        let b = try f.archive("../B/Series/Two.zip").deletingLastPathComponent()
        var draft = try f.plan()
        try LibraryFileDisk.addExternal([a, b], to: f.root.path, plan: &draft)
        let summary = try f.service.review(draft, root: f.root)
        let conflict = try #require(summary.conflicts.first)
        var skipping = draft
        skipping.discard(conflict)
        #expect(skipping.operations.map(\.target) == [f.path("Series"), f.path("Series/One.zip")])
        try draft.keepBoth(conflict, occupied: summary.occupied)
        try f.run(f.service.review(draft, root: f.root))
        #expect(try Set(f.repo.fetchAll().map(\.filepath)) == [f.path("Series/One.zip"), f.path("Series (2)/Two.zip")])
    }

    @Test func partiallyAppliedBatchDoesNotRepeatOrDelete() throws {
        let f = try Fixture(failTrash: true)
        try f.archive("Old.zip")
        try f.archive("Keep.zip")
        try f.scan()
        var draft = try f.plan()
        try draft.trash(f.node("Keep.zip"))
        try draft.move(f.node("Old.zip"), to: f.path("New.zip"))
        let summary = try f.service.review(draft, root: f.root)
        #expect(throws: LibraryFileIssue.access) { try f.run(summary, remove: true, confirmed: true) }
        #expect(try f.repo.fetchByFilepath(f.path("New.zip")) != nil)
        #expect(try f.repo.fetchByFilepath(f.path("Keep.zip"))?.exist == true)
        #expect(throws: LibraryFileIssue.changed) { try f.run(summary, confirmed: true) }
        #expect(try f.service.pending() == nil)
    }

    @Test func cancellationBetweenCommitsStopsBeforeNextSource() async throws {
        let f = try Fixture()
        try f.archive("One.zip")
        try f.archive("Two.zip")
        try f.scan()
        var draft = try f.plan()
        try draft.move(f.node("One.zip"), to: f.path("First.zip"))
        try draft.move(f.node("Two.zip"), to: f.path("Second.zip"))
        let service = f.service
        let root = f.root
        let review = try service.review(draft, root: root)
        let task = Task.detached {
            try service.execute(review, root: root, removeRecords: false, trashConfirmed: false) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try f.repo.fetchByFilepath(f.path("First.zip")) != nil)
        #expect(try f.repo.fetchByFilepath(f.path("Two.zip")) != nil)
        #expect(try f.service.pending() == nil)
    }

    private struct Credentials: CredentialStore {
        func string(forKey key: String) -> String { "" }
        func set(_ value: String, forKey key: String) {}
        func removeValue(forKey key: String) {}
    }

    @MainActor private func browser(_ f: Fixture, reader: @escaping LibraryDirectoryCache.Reader = LibraryFileDisk.list) async throws -> (LibraryFileStore, AppPreferences) {
        let domain = TestRunResources.newDefaultsDomain()
        let defaults = try #require(UserDefaults(suiteName: domain))
        defaults.set(false, forKey: "NyaEH.management.files.tree")
        let prefs = AppPreferences(userDefaults: defaults, credentialStore: Credentials(), applicationLanguageDefaults: defaults,
                                   applicationLanguageDomain: domain, libraryBookmarks: .ordinary)
        try prefs.setLibraryRoot(url: f.root)
        let catalog = CatalogStore(service: f.service.library)
        catalog.refresh()
        let store = LibraryFileStore(catalog: catalog, journalDirectory: f.base, reader: reader)
        store.configure(prefs)
        await store.load()
        return (store, prefs)
    }

    @MainActor private func settle(_ store: LibraryFileStore) async throws {
        while store.working { try await Task.sleep(for: .milliseconds(5)) }
        await store.load()
    }

    @MainActor @Test func directBrowserAndHistory() async throws {
        let f = try Fixture()
        try f.archive("One.zip")
        try f.scan()
        let (store, prefs) = try await browser(f)
        #expect(store.canEdit && store.recursive && !store.hidden)
        #expect(prefs.libraryFileInspectorVisible && !prefs.libraryFileGrid)
        for width in [490, 1050] {
            prefs.libraryFileGrid = width == 490
            let screen = LibraryFileManagementView(store: store, preferences: prefs, onSelect: { _ in },
                onRead: { _ in }, onImport: {})
            let host = NSHostingController(rootView: screen)
            let proposed = CGSize(width: width, height: 540)
            #expect(host.sizeThatFits(in: proposed) == proposed)
        }
        store.create("Shelf")
        try await settle(store)
        #expect(store.review == nil && !store.canUndo)
        #expect(try f.node("Shelf").isFolder)
        store.move([try f.node("One.zip")], to: f.path("Shelf"))
        try await settle(store)
        #expect(store.review == nil && store.canUndo)
        #expect(store.catalog.books.first?.filepath == f.path("Shelf/One.zip"))
        store.go(f.path("Shelf"))
        try await settle(store)
        store.rename(try f.node("Shelf/One.zip"), to: "Two")
        try await settle(store)
        #expect(store.directory == f.path("Shelf"))
        #expect(try f.node("Shelf/Two.zip").kind == .archive)
        store.undo()
        try await settle(store)
        #expect(store.canRedo && store.canUndo)
        #expect(try f.node("Shelf/One.zip").kind == .archive)
        store.undo(redo: true)
        try await settle(store)
        #expect(store.catalog.books.first?.filepath == f.path("Shelf/Two.zip"))
        store.rename(try f.node("Shelf"), to: "Renamed")
        try await settle(store)
        #expect(store.review == nil && store.directory == f.path("Renamed"))
        #expect(store.catalog.books.first?.filepath == f.path("Renamed/Two.zip"))
        store.undo()
        try await settle(store)
        #expect(store.directory == f.path("Shelf") && store.error == nil)
        store.undo()
        try await settle(store)
        // A new occupant at the original location must block the inverse move.
        try f.archive("One.zip")
        store.undo()
        try await settle(store)
        #expect(store.error != nil && store.canUndo && store.review == nil)
        #expect(try f.node("Shelf/One.zip").kind == .archive)
        #expect(try f.node("One.zip").kind == .archive)
    }

    @MainActor @Test func batchConfirmationAndFolderGuards() async throws {
        let f = try Fixture()
        try f.archive("A.cbz")
        try f.archive("B.zip")
        try f.archive("Shelf/third.cbz")
        try f.scan()
        let (store, _) = try await browser(f)
        let both = [try f.node("A.cbz"), try f.node("B.zip")]
        store.move(both, to: f.path("Shelf"))
        try await settle(store)
        #expect(!store.catalog.canChooseLibraryRoot && store.review != nil)
        store.cancelReview()
        #expect(store.catalog.canChooseLibraryRoot && !store.canUndo)
        #expect(try f.node("A.cbz") == both[0])
        store.move(both, to: f.path("Shelf"))
        try await settle(store)
        store.confirm(try #require(store.review), removeRecords: false)
        try await settle(store)
        store.undo()
        try await settle(store)
        #expect(store.review?.plan.operations.count == 2)
        store.confirm(try #require(store.review), removeRecords: false)
        try await settle(store)
        #expect(try f.node("B.zip") == both[1])
        #expect(store.canRedo && !store.canUndo)
        store.create("Target")
        try await settle(store)
        #expect(!store.canRedo)
        store.move([try f.node("Shelf")], to: f.path("Target"))
        try await settle(store)
        #expect(store.review?.plan.operations.first?.contents.count == 1)
        store.confirm(try #require(store.review), removeRecords: false)
        try await settle(store)
        store.undo()
        try await settle(store)
        #expect(store.review != nil)
        store.cancelReview()
        try f.archive("Target/Shelf/extra.zip")
        store.undo()
        try await settle(store)
        #expect(store.error != nil && store.review == nil)
        #expect(try f.node("Target/Shelf/extra.zip").kind == .archive)
    }

    @MainActor @Test func directCopySkipConflictAndTrash() async throws {
        let f = try Fixture()
        let url = try f.archive("../Drop/Book.zip")
        try Data().write(to: f.base.appendingPathComponent("Drop/Notes.txt"))
        let (store, _) = try await browser(f)
        store.add([url.deletingLastPathComponent()], to: store.root)
        try await settle(store)
        #expect(store.review == nil && !store.canUndo)
        #expect(store.outcome?.skipped.map(FilePath.name) == ["Notes.txt"])
        #expect(store.catalog.books.count == 1)
        store.add([url], to: f.path("Drop"))
        try await settle(store)
        let op = try #require(store.review?.plan.operations.first)
        store.resolve(op, keeping: true)
        try await settle(store)
        let review = try #require(store.review)
        #expect(review.plan.operations.first?.target == f.path("Drop/Book (2).zip"))
        #expect(try LibraryFileDisk.existing(f.path("Drop/Book (2).zip")) == nil)
        store.confirm(review, removeRecords: false)
        try await settle(store)
        #expect(store.catalog.books.count == 2)
        store.trash([try f.node("Drop/Book.zip")])
        try await settle(store)
        #expect(store.review?.plan.hasTrash == true)
        store.cancelReview()
        store.trash([try f.node("Drop/Book.zip")])
        try await settle(store)
        store.confirm(try #require(store.review), removeRecords: false)
        try await settle(store)
        #expect(store.catalog.books.count == 2 && !store.canUndo)
        #expect(try f.repo.fetchByFilepath(f.path("Drop/Book.zip"))?.status == .missing)
    }

    @MainActor @Test func editsBlockDuringOtherWorkAndAfterReplacement() async throws {
        let f = try Fixture()
        try f.archive("One.zip")
        let (store, prefs) = try await browser(f)
        store.catalog.isScanning = true
        store.create("Blocked")
        try await settle(store)
        #expect(store.error != nil && !store.catalog.isEditingLibraryFiles)
        #expect(try LibraryFileDisk.existing(f.path("Blocked")) == nil)
        store.catalog.isScanning = false
        store.error = nil
        store.rename(try f.node("One.zip"), to: "Two")
        try await settle(store)
        try FileManager.default.moveItem(atPath: f.path("Two.zip"), toPath: f.path("Other.zip"))
        try f.archive("Two.zip")
        store.undo()
        try await settle(store)
        #expect(store.error != nil && store.canUndo)
        #expect(try LibraryFileDisk.existing(f.path("One.zip")) == nil)
        let other = try Fixture()
        try prefs.setLibraryRoot(url: other.root)
        store.configure(prefs)
        await store.load()
        #expect(!store.canUndo && !store.canRedo)
    }

    @Test func recoveryNeverReplaysMove() throws {
        let f = try Fixture()
        try f.archive("One.zip")
        try f.scan()
        var draft = try f.plan()
        try draft.move(f.node("One.zip"), to: f.path("New.zip"))
        let review = try f.service.review(draft, root: f.root)
        let op = draft.operations[0]
        let record = LibraryFileReceipt(root: draft.root, identity: draft.rootIdentity, operation: op,
            links: review.links[op.id] ?? [], removeRecords: false)
        try JSONEncoder().encode(record).write(to: f.service.journal)
        try LibraryFileDisk.publish(op, in: draft)
        try f.service.recover(root: f.root)
        try f.service.recover(root: f.root)
        #expect(try f.repo.fetchByFilepath(f.path("New.zip")) != nil)
        #expect(try f.service.pending() == nil)
        #expect(!FileManager.default.fileExists(atPath: f.path("One.zip")))
    }

    @Test func interruptedTrashCannotRemoveRecordsOnRestart() throws {
        let f = try Fixture()
        let url = try f.archive("One.zip")
        try f.scan()
        var draft = try f.plan()
        try draft.trash(f.node("One.zip"))
        let review = try f.service.review(draft, root: f.root)
        let op = draft.operations[0]
        let record = LibraryFileReceipt(root: draft.root, identity: draft.rootIdentity, operation: op,
            links: review.links[op.id] ?? [], removeRecords: true)
        try JSONEncoder().encode(record).write(to: f.service.journal)
        try FileManager.default.moveItem(at: url, to: f.base.appendingPathComponent("MovedByOtherProcess.zip"))
        #expect(throws: LibraryFileIssue.recovery) { try f.service.recover(root: f.root) }
        #expect(throws: LibraryFileIssue.changed) { try f.service.acknowledge(UUID()) }
        try f.service.acknowledge(op.id)
        #expect(try f.repo.fetchByFilepath(url.path) != nil)
        #expect(try f.service.pending() == nil)
    }

    @Test func nestedTargetInPendingMoveAndForeignDirectoryReplacement() throws {
        let f = try Fixture()
        try f.archive("A/Sub/One.zip")
        try f.archive("Two.zip")
        try f.scan()
        var draft = try f.plan()
        try draft.move(f.node("A"), to: f.path("B"))
        try draft.move(f.node("Two.zip"), to: f.path("B/Sub/Two.zip"))
        let review = try f.service.review(draft, root: f.root)
        try f.run(review)
        #expect(try f.repo.fetchByFilepath(f.path("B/Sub/Two.zip")) != nil)
        var other = try f.plan()
        try other.create("New", in: f.path("B/Sub"))
        let checked = try f.service.review(other, root: f.root)
        try FileManager.default.moveItem(atPath: f.path("B/Sub"), toPath: f.path("B/Previous"))
        try FileManager.default.createDirectory(atPath: f.path("B/Sub"), withIntermediateDirectories: false)
        #expect(throws: LibraryFileIssue.changed) { try f.run(checked) }
        #expect(!FileManager.default.fileExists(atPath: f.path("B/Sub/New")))
    }

    @MainActor @Test func browsingReusesDirectoryAndSearchScope() async throws {
        let f = try Fixture()
        try f.archive("Shelf/Deep/Book.zip")
        try f.archive("First.cbz")
        let reads = Mutex([String]())
        let (store, prefs) = try await browser(f) { plan, path, hidden in
            reads.withLock { $0.append(path) }
            return try LibraryFileDisk.list(plan, directory: path, hidden: hidden)
        }
        let root = f.root.path
        let plan = try #require(store.plan)
        let cache = store.cache
        let url = f.root
        async let totals = cache.list(root, url: url, plan: plan)
        async let second = cache.list(root, url: url, plan: plan)
        let counts = try await (totals.count, second.count)
        #expect(counts.0 == 2 && counts.1 == 2)
        store.sort = .modified
        store.ascending = false
        store.filter = .folder
        await store.load()
        #expect(store.entries.map(\.name) == ["Shelf"])
        store.setVisible(false)
        store.setVisible(true)
        store.configure(prefs)
        store.updateIndex()
        store.filter = .all
        store.query = "Book"
        await store.load()
        #expect(store.entries.isEmpty && reads.withLock { $0 } == [root])
        store.submitSearch()
        await store.load()
        #expect(store.entries.map(\.name) == ["Book.zip"])
        #expect(reads.withLock { $0.count } == 3)
        store.query = "Deep"
        await store.load()
        #expect(store.entries.isEmpty)
        store.submitSearch()
        await store.load()
        #expect(store.entries.map(\.name) == ["Deep"])
        store.query = ""
        store.go(f.path("Shelf"))
        await store.load()
        store.travel(backwards: true)
        await store.load()
        store.toggle(f.path("Shelf"))
        await store.load()
        store.toggle(f.path("Shelf"))
        await store.load()
        #expect(reads.withLock { $0.count } == 3)
        try f.archive("Finder.zip")
        store.sort = .name
        await store.load()
        #expect(!store.entries.contains { $0.name == "Finder.zip" })
        store.refresh(prefs)
        await store.load()
        #expect(store.entries.contains { $0.name == "Finder.zip" })
        #expect(reads.withLock { $0.count } == 4)
        store.create("New")
        try await settle(store)
        #expect(store.entries.contains { $0.name == "New" })
        let displayedRoot = store.tree.first?.node.identity
        #expect(try displayedRoot == LibraryFileDisk.entry(root).identity)
        #expect(reads.withLock { $0.count } == 5)
        store.filter = .archive
        store.recursive = false
        store.query = "Book"
        store.submitSearch()
        await store.load()
        #expect(!store.searchingSubfolders && store.entries.isEmpty)
        #expect(reads.withLock { $0.count } == 5)
    }

    @MainActor @Test func offlineReconnectionPreservesLocationAndRejectsReplacement() async throws {
        let f = try Fixture()
        try f.archive("Shelf/Leaf/Book.cbz")
        let (store, prefs) = try await browser(f)
        let mount = try #require(prefs.libraryAccess.device?.mount)
        let parked = f.base.appendingPathComponent("Disconnected")
        let manager = FileManager.default
        store.setVisible(true)
        store.go(f.path("Shelf/Leaf"))
        await store.load()
        store.disconnected(mount)
        try manager.moveItem(at: f.root, to: parked)
        #expect(store.connectionIssue == .offline && !store.canEdit && store.entries.isEmpty)
        #expect(store.savedPath == f.root.path && store.canRefresh)
        store.mounted("/Volumes/Other")
        await store.load()
        #expect(store.connectionIssue == .offline)
        try manager.createDirectory(at: f.root, withIntermediateDirectories: true)
        store.mounted(mount)
        await store.load()
        #expect(store.connectionIssue == .identity && !store.canEdit)
        let key = store.revision
        store.mounted(mount)
        #expect(store.revision == key)
        store.disconnected(mount)
        try manager.moveItem(at: f.root, to: f.base.appendingPathComponent("Unrelated"))
        try manager.moveItem(at: parked, to: f.root)
        store.setVisible(false)
        store.mounted(mount)
        #expect(store.connectionIssue == .offline)
        store.setVisible(true)
        await store.load()
        #expect(store.canEdit && store.directory == f.path("Shelf/Leaf"))
        #expect(store.entries.map(\.name) == ["Book.cbz"])
        store.disconnected(mount)
        try manager.moveItem(atPath: f.path("Shelf/Leaf"), toPath: f.path("Shelf/Renamed"))
        store.mounted(mount)
        await store.load()
        #expect(store.canEdit == true)
        #expect(store.directory == f.path("Shelf"))
        store.go(f.path("Shelf/Renamed"))
        await store.load()
        store.disconnected(mount)
        try manager.moveItem(atPath: f.path("Shelf"), toPath: f.path("Elsewhere"))
        store.mounted(mount)
        await store.load()
        #expect(store.canEdit == true)
        #expect(store.directory == f.root.path)
    }

    @MainActor @Test func detachedAtLaunchCanRetryWithoutReselecting() async throws {
        let f = try Fixture()
        try f.archive("Book.cbz")
        try f.scan()
        let (_, prefs) = try await browser(f)
        let parked = f.base.appendingPathComponent("Offline")
        try FileManager.default.moveItem(at: f.root, to: parked)
        let catalog = CatalogStore(service: f.service.library)
        catalog.refresh()
        let store = LibraryFileStore(catalog: catalog, journalDirectory: f.base)
        store.configure(prefs)
        await store.load()
        #expect(!store.canEdit && store.connectionIssue != nil && store.canRefresh)
        #expect(prefs.libraryRootPath == f.root.path && catalog.books.first?.exist == true)
        try FileManager.default.moveItem(at: parked, to: f.root)
        store.refresh(prefs)
        await store.load()
        #expect(store.connectionIssue == nil && store.entries.count == 1)
    }

    @Test func copyPublicationGapCanBeReconciledExactlyOnce() throws {
        let f = try Fixture()
        let input = try f.archive("../Sample.cbz")
        var plan = try f.plan()
        try LibraryFileDisk.addExternal([input], to: plan.root, plan: &plan)
        let op = try #require(plan.operations.first)
        var record = LibraryFileReceipt(root: plan.root, identity: plan.rootIdentity, operation: op,
            links: [], removeRecords: false, device: try .read(f.root))
        try LibraryFileDisk.publish(op, in: plan) { proof in
            record.proof = proof
            try JSONEncoder().encode(record).write(to: f.service.journal, options: .atomic)
        }
        #expect(try f.repo.fetchAll().isEmpty)
        #expect(record.proof?.digest != nil)
        try f.service.recover(root: f.root)
        try f.service.recover(root: f.root)
        #expect(try f.repo.fetchAll().map(\.filepath) == [op.target])
        #expect(try Data(contentsOf: input) == Data(contentsOf: URL(fileURLWithPath: op.target)))
    }

    @Test func interruptedCopyRejectsTampering() throws {
        let f = try Fixture()
        let input = try f.archive("../Sample.cbz")
        var plan = try f.plan()
        try LibraryFileDisk.addExternal([input], to: plan.root, plan: &plan)
        let op = try #require(plan.operations.first)
        var record = LibraryFileReceipt(root: plan.root, identity: plan.rootIdentity, operation: op,
            links: [], removeRecords: false, device: try .read(f.root))
        try LibraryFileDisk.publish(op, in: plan) { proof in
            record.proof = proof
            try JSONEncoder().encode(record).write(to: f.service.journal, options: .atomic)
        }
        let file = try FileHandle(forWritingTo: URL(fileURLWithPath: op.target))
        try file.write(contentsOf: Data([0xff]))
        try file.close()
        #expect(throws: LibraryFileIssue.recovery) { try f.service.recover(root: f.root) }
        #expect(try f.service.pending() != nil && f.repo.fetchAll().isEmpty)
    }

    @Test(arguments: [true, false])
    func confirmedCleanupChecksOwnershipAgain(replaced: Bool) throws {
        let f = try Fixture()
        let input = try f.archive("../Sample.cbz")
        var plan = try f.plan()
        try LibraryFileDisk.addExternal([input], to: plan.root, plan: &plan)
        let op = try #require(plan.operations.first)
        let partial = URL(fileURLWithPath: op.partialPath)
        try Data([1,2,3]).write(to: partial)
        let writer = try FileHandle(forWritingTo: partial)
        let proof = try LibraryCopyProof(descriptor: writer.fileDescriptor, parent: plan.rootIdentity.inode)
        try writer.close()
        let record = LibraryFileReceipt(root: plan.root, identity: plan.rootIdentity, operation: op,
            links: [], removeRecords: false, device: try .read(f.root), proof: proof)
        try JSONEncoder().encode(record).write(to: f.service.journal)
        let copy = try #require(try f.service.partial(root: f.root))
        #expect(copy.verified)
        #expect(throws: LibraryFileIssue.recovery) { try f.service.recover(root: f.root) }
        if replaced {
            try Data([4,5,6]).write(to: partial, options: .atomic)
            #expect(throws: LibraryFileIssue.changed) { try f.service.trashPartial(copy, root: f.root) }
            #expect(try f.service.partial(root: f.root)?.verified == false)
            #expect(try Data(contentsOf: partial) == Data([4,5,6]))
            #expect(try f.service.pending() != nil)
        } else {
            try f.service.trashPartial(copy, root: f.root)
            #expect(try f.service.pending() == nil)
            #expect(try Data(contentsOf: f.base.appendingPathComponent("SimulatedTrash")) == Data([1,2,3]))
        }
        #expect(FileManager.default.fileExists(atPath: input.path))
    }

    @MainActor @Test func cancelledSearchCannotOverwriteRestart() async throws {
        let f = try Fixture()
        try f.archive("Deep/Sub/Other.zip")
        try f.archive("Here.cbz")
        let gate = DispatchSemaphore(value: 0)
        let began = AsyncStream<Void>.makeStream()
        let (store, prefs) = try await browser(f) { plan, path, hidden in
            if path.hasSuffix("/Deep") {
                began.continuation.yield(())
                _ = gate.wait(timeout: .now() + 3)
            }
            return try LibraryFileDisk.list(plan, directory: path, hidden: hidden)
        }
        store.query = "Other"
        store.submitSearch()
        let stale = Task { await store.load() }
        for await _ in began.stream { break }
        stale.cancel()
        store.query = "Here"
        let current = Task { await store.load() }
        gate.signal()
        await current.value
        await stale.value
        #expect(store.entries.map(\.name) == ["Here.cbz"] && !store.loading)
        #expect(!store.searchingSubfolders && store.listingError == nil)
        store.refresh(prefs)
        await store.load()
        #expect(store.entries.count == 1)
    }

    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["NYAEH_RUN_PERFORMANCE_TESTS"] == "1"))
    func idleBrowserDoesNotPoll() async throws {
        let f = try Fixture()
        try f.archive("Book.zip")
        let reads = Mutex(0)
        let (store, prefs) = try await browser(f) { plan, path, hidden in
            reads.withLock { $0 += 1 }
            return try LibraryFileDisk.list(plan, directory: path, hidden: hidden)
        }
        let screen = LibraryFileManagementView(store: store, preferences: prefs, onSelect: { _ in },
            onRead: { _ in }, onImport: {})
        let host = NSHostingController(rootView: screen.environment(LibraryFileDragSession()))
        let window = NSWindow(contentViewController: host)
        window.setContentSize(NSSize(width: 980, height: 580))
        window.contentView?.layoutSubtreeIfNeeded()
        let initial = store.revision
        try await Task.sleep(for: .seconds(60))
        #expect(store.revision == initial)
        #expect(reads.withLock { $0 } == 1)
        window.contentViewController = nil
    }
}
