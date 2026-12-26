import SwiftUI

/// One launcher per main window. An in-flight request never takes ownership of the displayed
/// session (or its file lease) until its first page is ready and the old progress is durable.
@MainActor @Observable
final class BookReaderLauncher {
    private let readerWindowPresenter = ModernBookReaderWindowPresenter()
    private let catalog: CatalogStore
    private let preferences: AppPreferences
    private var readerLaunchTask: Task<Void, Never>?
    private var pending: Request?
    private var active: Request?

    private struct Request {
        let id = UUID()
        let book: LibraryBook
        let sourceVisit: UUID?
    }

    init(catalog: CatalogStore, preferences: AppPreferences) {
        self.catalog = catalog
        self.preferences = preferences
    }

    var launchingReaderBookID: LibraryBook.ID? { pending?.book.id }
    func isReading(_ book: LibraryBook) -> Bool { active?.book.id == book.id }

    /// A nil page means resume (or simply focus an existing window). Explicit jumps, including
    /// starting over at zero, use the current reader session without touching its archive again.
    func openReader(for requested: LibraryBook, title: String? = nil, page: Int? = nil,
                    sourceVisit: UUID? = nil, onFailure: ((String) -> Void)? = nil) {
        guard let book = catalog.book(id: requested.id), let databaseID = book.databaseID,
              !catalog.deletingBookIDs.contains(databaseID) else { return }
        cancelPending()
        if isReading(book) {
            readerWindowPresenter.activate(page: page)
            return
        }
        guard !catalog.isEditingLibraryFiles else {
            let message = preferences.localizer.string(.filesBusy)
            catalog.loadError = message
            onFailure?(message)
            return
        }
        let request = Request(book: book, sourceVisit: sourceVisit)
        let id = request.id
        pending = request
        readerLaunchTask = Task { @MainActor [self] in
            var transferred = false
            defer {
                if !transferred { catalog.openReaderPaths[id] = nil }
                if pending?.id == id { pending = nil; readerLaunchTask = nil }
            }
            guard !Task.isCancelled, !catalog.isEditingLibraryFiles else { return }
            catalog.openReaderPaths[id] = book.filepath
            do {
                guard let root = try preferences.resolvedLibraryRootURL() else {
                    throw NyaEHError.libraryFolderPermissionRequired
                }
                let session = try await Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return try BookDetailArchive.open(book.filepath, root: root)
                }.cancellableValue
                try Task.checkCancellation()
                let count = await session.pageCount()
                let initial = page ?? BookDetailReadingActionPolicy.initialPage(for: catalog.readingState(for: book))
                let target = ReaderNavigationPolicy.alignedIndex(initial, totalPages: count,
                                                                  layout: preferences.readerDisplayPreferences.layoutMode)
                let batch = try await session.load(indices: [target])
                guard let first = batch.pages.first, first.image != nil else {
                    throw NyaEHError.unreadableArchive(book.filepath)
                }
                try Task.checkCancellation()
                if let previous = active?.book,
                   !(await catalog.commitReadingProgressForHandoff(for: previous)) {
                    if !Task.isCancelled, let message = catalog.loadError { onFailure?(message) }
                    return
                }
                guard !Task.isCancelled, pending?.id == id, !catalog.isEditingLibraryFiles,
                      !catalog.deletingBookIDs.contains(databaseID),
                      let current = catalog.book(id: book.id), current.filepath == book.filepath else { return }

                active = request
                transferred = true
                readerWindowPresenter.show(
                    title: title ?? BookTitleFormatter.displayTitle(for: current, mode: preferences.bookTitleDisplayMode),
                    pages: [BookReaderLoadedPage(decodedPage: first)],
                    initialPageID: target, totalPages: count, localizer: preferences.localizer, archiveSession: session,
                    displayPreferences: preferences.readerDisplayPreferences,
                    onDisplayPreferencesChange: { [preferences] in preferences.readerDisplayPreferences = $0 },
                    savedWindowFrame: preferences.savedReaderWindowFrame(),
                    onWindowFrameChange: preferences.saveReaderWindowFrame,
                    onProgress: { [weak self] pageIndex, totalPages, completed in
                        guard let self, self.active?.id == id else { return }
                        catalog.saveReadingProgress(for: book, currentPageIndex: pageIndex,
                                                    totalPages: totalPages, forceCompleted: completed)
                    },
                    onFlushProgress: { [weak self] in
                        guard let self, self.active?.id == id else { return }
                        catalog.flushReadingProgress(for: book)
                    },
                    releaseFile: { [weak self, weak catalog = self.catalog] in
                        catalog?.openReaderPaths[id] = nil
                        guard let self, self.active?.id == id else { return }
                        active = nil
                        catalog?.flushReadingProgress(for: book)
                    }
                )
                catalog.recordRead(for: current)
            } catch {
                guard !Task.isCancelled, pending?.id == id else { return }
                let message = BookDetailArchive.message(for: error, localizer: preferences.localizer)
                catalog.loadError = message
                onFailure?(message)
            }
        }
    }

    private func cancelPending() {
        readerLaunchTask?.cancel()
        readerLaunchTask = nil
        pending = nil
    }

    func cancelPending(from visit: UUID, bookID: LibraryBook.ID) {
        if pending?.sourceVisit == visit && pending?.book.id == bookID { cancelPending() }
    }

    func closeIfReading(_ book: LibraryBook) {
        if pending?.book.id == book.id { cancelPending() }
        if isReading(book) { readerWindowPresenter.close() }
    }

    func closeForDeletion(_ ids: Set<LibraryBook.DatabaseID>) {
        if let bookID = pending?.book.databaseID, ids.contains(bookID) { cancelPending() }
        if let bookID = active?.book.databaseID, ids.contains(bookID) { readerWindowPresenter.close() }
    }

    func resetProgress(for book: LibraryBook) {
        closeIfReading(book)
        catalog.resetReadingProgress(for: book)
    }

    func cancelReaderLaunchAndCloseWindow() {
        cancelPending()
        readerWindowPresenter.close()
    }
}

/// Window-owned actions survive grid recycling and do not capture a card's stale book.
@MainActor @Observable
final class BookCardActions: BookCardInteraction, BookCardFileRevealing {
    private let preferences: AppPreferences
    let launcher: BookReaderLauncher
    var notice: String?
    private(set) var noticeID = UUID()

    init(store: CatalogStore, preferences: AppPreferences) {
        self.preferences = preferences
        launcher = BookReaderLauncher(catalog: store, preferences: preferences)
    }

    func showNotice(_ message: String) {
        notice = message
        noticeID = UUID()
    }

    func read(_ book: LibraryBook) {
        launcher.openReader(for: book, onFailure: { [weak self] in self?.showNotice($0) })
    }

    func revealFile(_ book: LibraryBook) {
        do {
            let root = try preferences.resolvedLibraryRootURL()
            let scoped = root?.startAccessingSecurityScopedResource() == true
            defer { if scoped { root?.stopAccessingSecurityScopedResource() } }
            guard let url = CollectionMemberFinderReveal.fileURL(for: book.filepath, fileExists: {
                FileManager.default.isReadableFile(atPath: $0)
            }) else {
                showNotice(preferences.localizer.string(.managementFinderUnavailable))
                return
            }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } catch {
            showNotice(error.localizedDescription)
        }
    }

    func closeReader() {
        launcher.cancelReaderLaunchAndCloseWindow()
    }
}
