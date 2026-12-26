import Foundation
import Testing
@testable import NyaEHCore

struct BookDetailPreviewTests {
    @Test func initialCountAndSparseBatches() {
        let target = BookDetailPreviewPlan.indices(total: 500, loaded: [], target: 412, limit: 100)
        #expect(target.count <= 48)
        #expect(target.contains(412))
        #expect(!target.contains(0))
        let loaded = Set(target)
        #expect(BookDetailPreviewPlan.indices(total: 500, loaded: loaded, target: 412, limit: 100).isEmpty)
        #expect(BookDetailPreviewPlan.indices(total: 500, loaded: loaded, target: nil, limit: 100) == Array(0..<100))
        #expect(BookDetailPreviewPlan.indices(total: 500, loaded: loaded, target: nil, limit: 0) ==
                (0..<500).filter { !loaded.contains($0) })
        #expect(BookDetailPreviewPlan.indices(total: 500, loaded: [], target: 1024, limit: 0).last == 499)
        #expect(BookDetailPreviewPlan.indices(total: 0, loaded: [], target: 1, limit: 100).isEmpty)
        #expect(BookDetailPreviewPlan.indices(total: 6, loaded: [0, 3, 4], target: 1, limit: 50) == [1, 2, 5])
    }

    @Test @MainActor func retryKeepsRequestedRowsAndDoesNotLoadAnotherBatch() {
        let memory = BookDetailPreviewMemory()
        let book = LibraryBook(databaseID: 6, title: "Six", hash: "six", filepath: "/sample/6.cbz")
        memory.prepare(book, total: 205, target: nil, limit: 100, retry: false)
        memory.save(ReaderDecodedThumbnail(index: 12, path: "13.png", image: nil, decodedCost: 0), visible: [12])
        #expect(memory.failed == [12])
        memory.prepare(book, total: 205, target: nil, limit: 100, retry: true)
        #expect(memory.failed.isEmpty)
        #expect(memory.indices == Array(0..<100))
        memory.prepare(book, total: 205, target: nil, limit: 100, retry: false)
        #expect(memory.indices == Array(0..<200))
        memory.clear()
        #expect(!memory.matches(book))
        #expect(memory.indices.isEmpty)
    }

    @Test func sourceMustBeAnArchiveUnderTheSelectedRoot() throws {
        let base = TestRunResources.directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            .resolvingSymlinksInPath()
        let root = base.appendingPathComponent("library", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("book.cbz")
        let other = base.appendingPathComponent("outside.cbz")
        let link = root.appendingPathComponent("link.cbz")
        try Data().write(to: file)
        try Data().write(to: other)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: other)
        #expect(try BookDetailArchive.validatedFile(file.path, root: root).path == file.path)
        #expect(throws: LibraryFileIssue.unsafe) { try BookDetailArchive.validatedFile(other.path, root: root) }
        #expect(throws: LibraryFileIssue.unsafe) { try BookDetailArchive.validatedFile(link.path, root: root) }
        #expect(throws: LibraryFileIssue.changed) { try BookDetailArchive.validatedFile(root.path + "/missing.cbz", root: root) }
        #expect(throws: (any Error).self) { try BookDetailArchive.open(file.path, root: root) }
    }

    @Test func previewErrorsAreActionable() {
        let localizer = AppLocalizer(language: .zhHans)
        #expect(BookDetailArchive.message(for: LibraryConnectionError.offline, localizer: localizer) == localizer.string(.filesOffline))
        #expect(BookDetailArchive.message(for: LibraryFileIssue.access, localizer: localizer) == localizer.string(.filesAccess))
        let error = NSError(domain: "ZIPFoundation.Archive.ArchiveError", code: 13)
        #expect(BookDetailArchive.message(for: error, localizer: localizer) == localizer.string(.detailArchiveDamaged))
    }
}
