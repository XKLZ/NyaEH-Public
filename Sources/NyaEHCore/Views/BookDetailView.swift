// 本文件实现书籍详情、元数据维护、相关书籍、标签解释和按需阅读器，是最重的单书工作台。

import AppKit
import SwiftUI

struct BookDetailView: View {
    @Bindable var store: ReadingStore
    let visit: BookDetailVisit
    let isActive: Bool
    let maintenance: BookDetailMaintenanceActions
    let book: LibraryBook?
    let isTagTranslationEnabled: Bool
    let titleDisplayMode: BookTitleDisplayMode
    let readerInitialLoadLimit: Int
    let readerHoverPreviewDelayMilliseconds: Int
    let readerLauncher: BookReaderLauncher
    let usesExternalTransitionShell: Bool
    let readerLaunchRequestBookID: LibraryBook.ID?
    let onReaderLaunchRequestHandled: () -> Void
    let localizer: AppLocalizer
    let resolveLibraryRootURL: @MainActor () throws -> URL?
    let onSelectRelatedBook: (LibraryBook, _ read: Bool) -> Void
    let onOpenSeries: () -> Void
    let onSelectTag: (TagDisplaySummary) -> Void
    let onSelectArtwork: (TagDisplaySummary, Tag.DatabaseID?) -> Void
    let onSearchTag: (TagDisplaySummary) -> Void
    let onTitleModeFeedback: (String) -> Void

    @State private var localTitleMode: BookTitleDisplayMode?
    @Environment(\.bookDetailManagement) private var management
    @State private var tagSnapshot: BookDetailArtworkSnapshot?
    private var displayTags: [TagDisplaySummary] {
        guard let tagSnapshot, book?.id == tagSnapshot.bookID else { return [] }
        return tagSnapshot.tags
    }
    @State private var comparisonBookID: LibraryBook.ID?
    @State private var unreadBookID: LibraryBook.ID?
    @State private var scrollRequest = BookDetailScrollRequest(anchor: .fileInfo)
    @State private var pendingFileScroll: LibraryBook.ID?
    @State private var revealRequest: UUID?
    @State private var isDeleteBookConfirmationPresented = false
    @State private var deleteBookConfirmationText = ""
    @State private var deleteBookConfirmationCode = DeleteBookConfirmationCode.generate()
    @State private var activeTagExplanation: ActiveTagExplanation?
    @State private var tagPillFrames: [Tag.DatabaseID: CGRect] = [:]
    @Environment(\.artworkStyle) private var style
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayedPalette = ArtworkPalette.solid(BookDetailThemeColorPolicy.safeFallbackColor.nyaehHexString)
    // 详情页会在导航转场后再挂载重内容；session token 防止旧异步任务在用户切到另一本书后回写状态。
    @State private var deferredSectionsBookID: LibraryBook.ID?
    @State private var detailSession = BookDetailSessionToken.inactive
    @State private var hasConsumedExternalTransitionShell = false

    private var activeTitleMode: BookTitleDisplayMode {
        localTitleMode ?? titleDisplayMode
    }

    private var contentReplacementTransition: AnyTransition {
        shouldSuppressInitialContentReplacementMotion
            ? .identity
            : BookDetailContentReplacementMotion.transition
    }

    private var contentReplacementAnimation: Animation? {
        shouldSuppressInitialContentReplacementMotion
            ? nil
            : BookDetailContentReplacementMotion.animation
    }

    private var shouldSuppressInitialContentReplacementMotion: Bool {
        reduceMotion || BookDetailExternalTransitionShellPolicy.shouldSuppressContentReplacementMotion(
            usesExternalTransitionShell: usesExternalTransitionShell,
            hasConsumedExternalTransitionShell: hasConsumedExternalTransitionShell
        )
    }

    var body: some View {
        Group {
            if let book {
                detailContent(for: book)
            } else {
                ContentUnavailableView(
                    localizer.string(.selectBook),
                    systemImage: "sidebar.right",
                    description: Text(localizer.string(.bookMetadataDescription))
                )
            }
        }
        .navigationTitle(localizer.string(.details))
        .task(id: readerLaunchRequestBookID) {
            guard isActive, !Task.isCancelled, let requestID = readerLaunchRequestBookID,
                  let currentBook = book,
                  currentBook.id == requestID else { return }
            if let issue = BookDetailReadingStatus(book: currentBook, state: nil).fileIssue {
                store.catalog.loadError = localizer.string(.detailFileUnavailable) + " · " + localizer.string(issue.titleKey)
                onReaderLaunchRequestHandled()
                return
            }
            // This task may run before the replacement detail's onAppear/onChange.
            // The active route and its explicit request ID already identify the target.
            readerLauncher.openReader(for: currentBook,
                                      title: BookTitleFormatter.displayTitle(for: currentBook, mode: activeTitleMode),
                                      sourceVisit: visit.hostID)
            onReaderLaunchRequestHandled()
        }
    }

    private struct BookArtworkRequest: Equatable {
        let bookID: LibraryBook.ID
        let tags: String
        let translated: Bool
        let summary, resources, relations: Int
        let session: BookDetailSessionToken
        let active: Bool
    }

    private func detailContent(for book: LibraryBook) -> some View {
        let palette = CoverThemeColorCache.shared.cachedPalette(coverPath: book.coverPath) ?? displayedPalette
        let artwork = ArtworkThemeResolver.theme(palette, style: style, scheme: scheme, usage: .detail)
        let themeColor = Color(nsColor: artwork.accent)
        let title = BookTitleFormatter.displayTitle(for: book, mode: activeTitleMode)
        let groups = BookDetailTagOrganizer.groups(from: displayTags)
        let readingState = store.catalog.readingState(for: book)
        let reading = BookDetailReadingStatus(book: book, state: readingState)

        let series = detailSeries(for: book)
        let editions = versionActions(for: book)
        return BookDetailScrollChrome(
            book: book,
            visit: visit,
            isActive: isActive,
            loadingSections: deferredSectionsBookID != book.id || tagSnapshot?.bookID != book.id,
            title: title,
            titleMode: activeTitleMode,
            artwork: artwork,
            localizer: localizer,
            reading: reading,
            actions: heroActions(for: book, title: title, series: series, editions: editions),
            scrollRequest: scrollRequest,
            overlay: { size in
                tagExplanationOverlay(containerSize: size)
            },
            onTagPillFramesChange: { frames in
                tagPillFrames = frames
            },
            contentReplacementTransition: contentReplacementTransition,
            contentReplacementAnimation: contentReplacementAnimation
        ) {
            mainDetailColumn(
                book: book,
                title: title,
                themeColor: themeColor,
                groups: groups,
                showsDeferredSections: BookDetailReplacementPolicy.shouldShowDeferredSections(
                    mountedBookID: deferredSectionsBookID
                )
            )
            .animation(contentReplacementAnimation, value: book.id)
        }
        .sheet(isPresented: Binding(
            get: { comparisonBookID == book.id && isActive && editions != nil },
            set: { if !$0 { comparisonBookID = nil } }
        )) {
            if let editions {
                BookDetailVersionComparison(editions: editions, titleMode: titleDisplayMode, localizer: localizer) {
                    comparisonBookID = nil
                }
            }
        }
        .onChange(of: visit.actions.latest) { _, request in
            guard let request, request.bookID == book.id, isActive,
                  detailSession.matches(bookID: book.id) else { return }
            perform(request.action, for: book, title: title)
        }
        .alert(localizer.string(.cardMarkUnread), isPresented: Binding(
            get: { unreadBookID == book.id },
            set: { if !$0 { unreadBookID = nil } }
        )) {
            Button(localizer.string(.cancel), role: .cancel) {}
            Button(localizer.string(.cardMarkUnread), role: .destructive) {
                guard isActive, detailSession.matches(bookID: book.id) else { return }
                readerLauncher.resetProgress(for: book)
            }
        } message: {
            Text(localizer.string(.detailUnreadPrompt)
                 + (readerLauncher.isReading(book) ? "\n" + localizer.string(.detailUnreadClosesReader) : ""))
        }
        .focusedSceneValue(\.nyaehBookCommands, isActive ? bookCommandContext(for: book, title: title) : nil)
        .onAppear {
            consumeExternalTransitionShellIfNeeded()
            startDetailSession(for: book.id)
            NavigationPerformanceTracer.bookDetailDidAppear(bookID: book.id)
            NavigationPerformanceTracer.bookDetailMainColumnFirstFrameReady(bookID: book.id)
        }
        .onChange(of: book, initial: true) { _, next in visit.display(next) }
        .onDisappear {
            endDetailSession(for: book.id)
            NavigationPerformanceTracer.bookDetailDidDisappear(bookID: book.id)
        }
        .task(id: "build-\(book.id)-\(detailSession.revision)") {
            let session = detailSession
            guard isCurrentDetailSession(session, bookID: book.id) else {
                NavigationPerformanceTracer.bookDetailStaleTaskSkipped(bookID: book.id, taskName: "build")
                return
            }
            NavigationPerformanceTracer.bookDetailBuildStarted(bookID: book.id)
        }
        .task(id: "theme-\(book.id)-\(book.coverPath ?? "none")-\(detailSession.revision)") {
            let session = detailSession
            // 封面主题色解析可能触发图片解码，必须在回写前检查 session，避免旧书的颜色闪到新详情页。
            let resolution = await CoverThemeColorCache.shared.resolveColor(coverPath: book.coverPath)
            guard !Task.isCancelled, isCurrentDetailSession(session, bookID: book.id) else {
                NavigationPerformanceTracer.bookDetailStaleTaskSkipped(bookID: book.id, taskName: "themeColor")
                return
            }
            withAnimation(reduceMotion ? nil : BookDetailThemeColorPolicy.backgroundCrossfadeAnimation) {
                displayedPalette = resolution.palette ?? .solid(BookDetailThemeColorPolicy.safeFallbackColor.nyaehHexString)
            }
            NavigationPerformanceTracer.themeColorDidResolve(
                bookID: book.id,
                costMilliseconds: resolution.costMilliseconds,
                cacheHit: resolution.cacheHit
            )
            NavigationPerformanceTracer.coverThemeColorSlowResolve(
                bookID: book.id,
                costMilliseconds: resolution.costMilliseconds
            )
        }
        .task(id: "deferred-\(book.id)-\(detailSession.revision)") {
            let session = detailSession
            guard isCurrentDetailSession(session, bookID: book.id) else {
                NavigationPerformanceTracer.bookDetailStaleTaskSkipped(bookID: book.id, taskName: "deferred")
                return
            }
            if deferredSectionsBookID == nil {
                await Task.yield()
            }
            guard !Task.isCancelled, isCurrentDetailSession(session, bookID: book.id) else {
                NavigationPerformanceTracer.bookDetailStaleTaskSkipped(bookID: book.id, taskName: "deferred")
                return
            }
            deferredSectionsBookID = book.id
            NavigationPerformanceTracer.bookDetailDeferredSectionsMounted(bookID: book.id)
        }
        .task(id: BookArtworkRequest(bookID: book.id, tags: book.tags, translated: isTagTranslationEnabled,
                                     summary: store.catalog.tagSummaryRevision, resources: store.catalog.resourceRevision,
                                     relations: store.catalog.relationshipRevision, session: detailSession, active: isActive)) {
            let session = detailSession
            guard isActive, isCurrentDetailSession(session, bookID: book.id) else {
                NavigationPerformanceTracer.bookDetailStaleTaskSkipped(bookID: book.id, taskName: "displayTags")
                return
            }
            let tagStart = NavigationPerformanceTracer.displayTagsWillResolve(bookID: book.id)
            let resolved: BookDetailArtworkSnapshot
            do {
                resolved = try await store.catalog.detailArtwork(for: book, translated: isTagTranslationEnabled)
            } catch {
                guard !Task.isCancelled, isCurrentDetailSession(session, bookID: book.id) else { return }
                store.catalog.loadError = error.localizedDescription
                if tagSnapshot?.bookID != book.id {
                    tagSnapshot = BookDetailArtworkSnapshot(bookID: book.id, tags: [])
                }
                return
            }
            NavigationPerformanceTracer.displayTagsDidResolve(
                bookID: book.id,
                startedAt: tagStart,
                tagCount: resolved.tags.count
            )
            guard !Task.isCancelled, isCurrentDetailSession(session, bookID: book.id) else {
                NavigationPerformanceTracer.bookDetailStaleTaskSkipped(bookID: book.id, taskName: "displayTags")
                return
            }
            // Animating the first tag layout on a returning visit interpolates the
            // scroll bounds through a smaller document, losing the restored offset.
            let returning = tagSnapshot == nil && visit.verticalOffset > 0
            withAnimation(reduceMotion || returning ? nil : BookDetailReplacementPolicy.contentCrossfadeAnimation) {
                tagSnapshot = resolved
            }
        }
        .onChange(of: isActive) { _, active in
            if !active {
                revealRequest = nil
                readerLauncher.cancelPending(from: visit.hostID, bookID: book.id)
            }
        }
        .onChange(of: titleDisplayMode) { _, _ in
            localTitleMode = nil
        }
        .onChange(of: book.id) { oldID, _ in
            readerLauncher.cancelPending(from: visit.hostID, bookID: oldID)
            comparisonBookID = nil
            startBookReplacementSession(for: book.id)
        }
        .task(id: revealRequest) {
            guard isActive, let request = revealRequest else { return }
            let session = detailSession
            do {
                guard let root = try resolveLibraryRootURL() else { throw NyaEHError.libraryFolderPermissionRequired }
                let path = book.filepath
                let url = try await Task.detached(priority: .userInitiated) {
                    try Task.checkCancellation()
                    return try LibraryFileDisk.scoped(root) { try BookDetailArchive.validatedFile(path, root: root) }
                }.cancellableValue
                guard !Task.isCancelled, revealRequest == request, isCurrentDetailSession(session, bookID: book.id),
                      store.catalog.book(id: book.id)?.filepath == path else { return }
                LibraryFileDisk.scoped(root) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } catch {
                guard !Task.isCancelled, revealRequest == request, isCurrentDetailSession(session, bookID: book.id) else { return }
                store.catalog.loadError = BookDetailArchive.message(for: error, localizer: localizer)
            }
        }
        .sheet(isPresented: $isDeleteBookConfirmationPresented) {
            DeleteBookConfirmationSheet(
                book: book,
                confirmationCode: deleteBookConfirmationCode,
                confirmationText: $deleteBookConfirmationText,
                isDeleting: store.catalog.isDeletingBook,
                localizer: localizer,
                onCancel: { isDeleteBookConfirmationPresented = false },
                onDelete: {
                    readerLauncher.closeIfReading(book)
                    Task { @MainActor in
                        do {
                            let root = try resolveLibraryRootURL()
                            await store.catalog.deleteBookAndSourceFile(book, securityScopedRootURL: root)
                            if store.catalog.loadError == nil {
                                isDeleteBookConfirmationPresented = false
                                deleteBookConfirmationText = ""
                                deleteBookConfirmationCode = DeleteBookConfirmationCode.generate()
                            }
                        } catch { store.catalog.loadError = error.localizedDescription }
                    }
                }
            )
        }
    }

    private func startDetailSession(for bookID: LibraryBook.ID) {
        resetEphemeralDetailState()
        detailSession = detailSession.next(bookID: bookID)
        NavigationPerformanceTracer.bookDetailSessionStarted(bookID: bookID, revision: detailSession.revision)
    }

    private func startBookReplacementSession(for bookID: LibraryBook.ID) {
        resetEphemeralDetailStateForBookReplacement(nextBookID: bookID)
        detailSession = detailSession.next(bookID: bookID)
        NavigationPerformanceTracer.bookDetailSessionStarted(bookID: bookID, revision: detailSession.revision)
    }

    private func consumeExternalTransitionShellIfNeeded() {
        guard usesExternalTransitionShell, !hasConsumedExternalTransitionShell else {
            return
        }

        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            hasConsumedExternalTransitionShell = true
        }
    }

    private func endDetailSession(for bookID: LibraryBook.ID) {
        readerLauncher.cancelPending(from: visit.hostID, bookID: bookID)
        resetEphemeralDetailState()
        detailSession = detailSession.nextInactive()
        NavigationPerformanceTracer.bookDetailSessionEnded(bookID: bookID, revision: detailSession.revision)
    }

    private func resetEphemeralDetailState() {
        localTitleMode = nil
        tagSnapshot = nil
        clearActiveTagExplanation()
        tagPillFrames = [:]
        deferredSectionsBookID = nil
        unreadBookID = nil
        pendingFileScroll = nil
        revealRequest = nil
        isDeleteBookConfirmationPresented = false
        deleteBookConfirmationText = ""
    }

    private func resetEphemeralDetailStateForBookReplacement(nextBookID: LibraryBook.ID) {
        localTitleMode = nil
        clearActiveTagExplanation()
        tagPillFrames = [:]
        deferredSectionsBookID = BookDetailReplacementPolicy.deferredSectionsBookIDAfterBookChange(
            mountedBookID: deferredSectionsBookID,
            nextBookID: nextBookID
        )
        unreadBookID = nil
        pendingFileScroll = nil
        revealRequest = nil
        isDeleteBookConfirmationPresented = false
        deleteBookConfirmationText = ""
    }

    private func isCurrentDetailSession(_ session: BookDetailSessionToken, bookID: LibraryBook.ID) -> Bool {
        detailSession == session && detailSession.matches(bookID: bookID)
    }

    private func detailSeries(for book: LibraryBook) -> BookDetailSeries {
        BookDetailSeries(store.catalog.detailCollectionRelatedBooks(for: book), currentID: book.id)
    }

    private func versionActions(for book: LibraryBook) -> BookDetailEditions? {
        guard let group = book.versionGroupID else { return nil }
        let books = store.catalog.detailVersionRelatedBooks(for: book)
        guard books.count > 1, books.contains(where: { $0.id == book.id }) else { return nil }

        func currentVersions() -> [LibraryBook] {
            guard isActive, detailSession.matches(bookID: book.id),
                  let current = store.catalog.book(id: book.id), current.versionGroupID == group,
                  current.isUserHidden == book.isUserHidden else { return [] }
            return store.catalog.detailVersionRelatedBooks(for: current)
        }
        return BookDetailEditions(
            current: book, books: books, catalog: store.catalog,
            onSelect: { selected, read in
                guard read || selected.id != book.id,
                      let target = currentVersions().first(where: { $0.id == selected.id }) else { return }
                onSelectRelatedBook(target, read)
            },
            onCompare: {
                guard currentVersions().count > 1 else { return }
                comparisonBookID = book.id
            },
            onManage: management.map { navigation in
                {
                    guard currentVersions().count > 1 else { return }
                    navigation.open(book.id, .versions(String(group)))
                }
            }
        )
    }

    private func heroActions(for book: LibraryBook, title: String, series: BookDetailSeries,
                             editions: BookDetailEditions?) -> BookDetailHeroActions {
        func current() -> Bool { isActive && detailSession.matches(bookID: book.id) }
        return BookDetailHeroActions(
            localizer: localizer, editions: editions,
            series: seriesNavigation(for: book, members: series),
            isLaunchingReader: readerLauncher.launchingReaderBookID == book.id,
            onCycleTitle: { if current() { cycleTitleMode() } },
            onOpenReader: { openReader(for: book, title: title, page: $0) },
            onMarkCompleted: { if current() { store.catalog.setCardCompleted(true, book: book) } },
            onRequestUnread: { if current() { unreadBookID = book.id } },
            onToggleFavorite: { if current() { toggleMarked(for: book) } },
            onMenu: { visit.actions.send($0, to: book.id) },
            onShowFileInfo: {
                guard current() else { return }
                if visit.files.expanded {
                    scrollRequest = BookDetailScrollRequest(anchor: .fileInfo)
                } else {
                    pendingFileScroll = book.id
                    visit.files.expanded = true
                }
            },
            onReadNext: series.next != nil ? {
                guard current(), let source = store.catalog.book(id: book.id),
                      source.collectionID == book.collectionID, source.isUserHidden == book.isUserHidden,
                      store.catalog.readingState(for: source)?.isCompleted == true,
                      let next = detailSeries(for: source).next else { return }
                onSelectRelatedBook(next, true)
            } : nil
        )
    }

    private func perform(_ action: BookDetailAction, for book: LibraryBook, title: String) {
        guard isActive, detailSession.matches(bookID: book.id),
              let book = store.catalog.book(id: book.id) else { return }
        switch action {
        case .locateFile: management?.open(book.id, .file)
        case .revealFile: revealRequest = UUID()
        case .openGallery:
            if let url = BookCardMetadata(book: book).url { NSWorkspace.shared.open(url) }
        case .copyURL:
            if let url = BookCardMetadata(book: book).url { copyToPasteboard(url.absoluteString) }
        case .toggleHidden:
            guard !store.catalog.isDeletingBook else { return }
            store.catalog.setUserHidden(!book.isUserHidden, for: book)
        case .copyTitle: copyBookTitle(title)
        case .editMetadata: maintenance.editMetadata(for: book)
        case .fetchMetadata:
            if maintenance.canFetchMetadataCommand(for: book) { maintenance.fetchMetadata(for: book) }
        case .rescanCover:
            if maintenance.canRescanCoverCommand { maintenance.rescanCover(for: book) }
        case .trash:
            guard !store.catalog.isDeletingBook else { return }
            deleteBookConfirmationText = ""
            deleteBookConfirmationCode = DeleteBookConfirmationCode.generate()
            isDeleteBookConfirmationPresented = true
        }
    }

    private func cycleTitleMode() {
        let nextMode = activeTitleMode.next
        withAnimation(reduceMotion ? nil : BookDetailTitleModeMotion.animation) {
            localTitleMode = nextMode
        }
        onTitleModeFeedback(localizer.string(nextMode.titleKey))
    }

    private func openReader(for book: LibraryBook, title: String, page: Int? = nil) {
        guard isActive, detailSession.matches(bookID: book.id) else { return }
        readerLauncher.openReader(for: book, title: title, page: page, sourceVisit: visit.hostID)
    }

    @ViewBuilder
    private func tagExplanationOverlay(containerSize: CGSize) -> some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if let activeTagExplanation,
                   let anchorFrame = tagPillFrames[activeTagExplanation.id] {
                    BookDetailTagExplanationOverlay(
                        explanation: activeTagExplanation,
                        anchorFrame: anchorFrame,
                        containerSize: containerSize,
                        localizer: localizer
                    )
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    .animation(.snappy(duration: 0.16), value: activeTagExplanation.id)
                }
            }
            .allowsHitTesting(false)
            .animation(.snappy(duration: 0.16), value: activeTagExplanation?.id)
    }

    private func showTagExplanation(_ tag: TagDisplaySummary) {
        withAnimation(.snappy(duration: 0.16)) {
            activeTagExplanation = ActiveTagExplanation(tag: tag)
        }
    }

    private func clearTagExplanation(_ tag: TagDisplaySummary) {
        guard activeTagExplanation?.id == tag.id else {
            return
        }
        clearActiveTagExplanation()
    }

    private func clearActiveTagExplanation() {
        withAnimation(.snappy(duration: 0.16)) {
            activeTagExplanation = nil
        }
    }

    private func mainDetailColumn(
        book: LibraryBook,
        title: String,
        themeColor: Color,
        groups: BookDetailTagGroups,
        showsDeferredSections: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if let tagSnapshot, tagSnapshot.bookID == book.id, !groups.workTags.isEmpty {
                BookDetailArtworkSection(snapshot: tagSnapshot, catalog: store.catalog, visit: visit,
                    actions: BookDetailArtworkActions(
                        localizer: localizer, select: onSelectArtwork, search: onSearchTag,
                        follow: toggleFollowedTag, showIntro: showTagExplanation,
                        hideIntro: clearTagExplanation, copy: copyToPasteboard
                    ))
                    .id(book.id)
            }

            if !groups.creatorTags.isEmpty {
                BookDetailSection(title: localizer.string(.detailAuthors), systemImage: "person.crop.square") {
                    GroupedTagSections(
                        bookID: book.id,
                        groups: groups.creatorGroups,
                        themeColor: themeColor,
                        localizer: localizer,
                        isCompact: false,
                        onSelectTag: onSelectTag,
                        onToggleFollowed: toggleFollowedTag,
                        onRequestExplanation: showTagExplanation,
                        onClearExplanation: clearTagExplanation
                    )
                }
            }

            if !groups.otherTags.isEmpty {
                BookDetailSection(title: localizer.string(.tags), systemImage: "tag") {
                    GroupedTagSections(
                        bookID: book.id,
                        groups: groups.otherGroups,
                        themeColor: themeColor,
                        localizer: localizer,
                        isCompact: true,
                        onSelectTag: onSelectTag,
                        onToggleFollowed: toggleFollowedTag,
                        onRequestExplanation: showTagExplanation,
                        onClearExplanation: clearTagExplanation
                    )
                }
            }

            if showsDeferredSections {
                BookDetailPreviewSection(
                    book: book,
                    isActive: isActive,
                    memory: visit.preview,
                    readingState: store.catalog.readingState(for: book),
                    initialLoadLimit: readerInitialLoadLimit,
                    hoverPreviewDelayMilliseconds: readerHoverPreviewDelayMilliseconds,
                    localizer: localizer,
                    resolveLibraryRootURL: resolveLibraryRootURL,
                    onOpenReader: { pageID in
                        openReader(for: book, title: title, page: pageID)
                    },
                    onLocate: { index in
                        guard isActive, detailSession.matches(bookID: book.id) else { return }
                        scrollRequest = BookDetailScrollRequest(anchor: .page(index))
                    }
                )
                .id(book.id)
                .transition(.identity)
            }

            BookDetailFileSection(
                book: book, state: visit.files, maintenance: maintenance,
                perform: { perform($0, for: book, title: title) }, copy: copyToPasteboard,
                onExpandedLayout: {
                    guard pendingFileScroll == book.id, isActive, detailSession.matches(bookID: book.id) else { return }
                    pendingFileScroll = nil
                    scrollRequest = BookDetailScrollRequest(anchor: .fileInfo)
                }
            )
            .id(BookDetailAnchor.fileInfo)
        }
    }

    private func seriesNavigation(for book: LibraryBook, members: BookDetailSeries) -> BookDetailSeriesNavigation? {
        guard let id = book.collectionID, let collection = store.catalog.collection(id: String(id)),
              members.books.count > 1, let index = members.index else { return nil }
        let scope = BookDetailVisit.SeriesScope(collectionID: id, hidden: book.isUserHidden)
        func currentBook() -> LibraryBook? {
            guard isActive, detailSession.matches(bookID: book.id),
                  let source = store.catalog.book(id: book.id), source.collectionID == id,
                  source.isUserHidden == scope.hidden else { return nil }
            return source
        }
        return BookDetailSeriesNavigation(
            collection: collection, members: members, index: index, catalog: store.catalog,
            scope: scope, memory: visit.seriesPosition(for: scope), titleMode: titleDisplayMode, localizer: localizer,
            onOpen: { if currentBook() != nil { onOpenSeries() } },
            onSelect: { selected in
                guard selected.id != book.id, let source = currentBook(),
                      let target = detailSeries(for: source).books.first(where: { $0.id == selected.id }) else { return }
                onSelectRelatedBook(target, false)
            },
            onManage: management.map { navigation in
                {
                    guard currentBook() != nil else { return }
                    navigation.open(book.id, .series(collection.id))
                }
            }
        )
    }

    private func bookCommandContext(for book: LibraryBook, title: String) -> NyaEHBookCommandContext {
        NyaEHBookCommandContext(
            canToggleFavorite: true,
            toggleFavorite: { toggleMarked(for: book) },
            canCopyTitle: !title.isEmpty,
            copyTitle: { copyBookTitle(title) },
            canFetchMetadata: maintenance.canFetchMetadataCommand(for: book),
            fetchMetadata: { maintenance.fetchMetadata(for: book) },
            canEditMetadata: true,
            editMetadata: { maintenance.editMetadata(for: book) },
            canRescanCover: maintenance.canRescanCoverCommand,
            rescanCover: { maintenance.rescanCover(for: book) }
        )
    }

    private func toggleMarked(for book: LibraryBook) {
        store.catalog.toggleMarked(for: book)
    }

    private func copyBookTitle(_ title: String) {
        copyToPasteboard(title)
    }

    private func toggleFollowedTag(_ tag: TagDisplaySummary) {
        store.catalog.setFollowed(
            !tag.isFollowed,
            for: tag,
            isTagTranslationEnabled: isTagTranslationEnabled
        )
    }

    private func copyToPasteboard(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}

private struct DeleteBookConfirmationSheet: View {
    let book: LibraryBook
    let confirmationCode: String
    @Binding var confirmationText: String
    let isDeleting: Bool
    let localizer: AppLocalizer
    let onCancel: () -> Void
    let onDelete: () -> Void

    private var canDelete: Bool {
        DeleteBookConfirmationCode.matches(input: confirmationText, code: confirmationCode)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(localizer.string(.trashBookTitle))
                .font(.title3)
                .fontWeight(.semibold)
            Text(localizer.string(.trashBookExplanation))
                .foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 6) {
                Text(book.title)
                    .fontWeight(.semibold)
                Text(book.filepath)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            Text("\(localizer.string(.trashBookCodePrompt)) \(confirmationCode)")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(localizer.string(.trashBookCodePlaceholder), text: $confirmationText)
                .textFieldStyle(.roundedBorder)

            HStack {
                Spacer()
                Button(localizer.string(.cancel), action: onCancel)
                    .disabled(isDeleting)
                Button(localizer.string(.moveToTrash), role: .destructive, action: onDelete)
                    .disabled(!canDelete || isDeleting)
            }
        }
        .padding(22)
        .frame(width: 560)
        .interactiveDismissDisabled(isDeleting)
    }
}

enum DeleteBookConfirmationCode {
    static func generate(randomNumber: () -> Int = { Int.random(in: 0...9999) }) -> String {
        String(format: "%04d", min(max(randomNumber(), 0), 9999))
    }

    static func matches(input: String, code: String) -> Bool {
        input.trimmingCharacters(in: .whitespacesAndNewlines) == code
    }
}

enum BookDetailStickyHeaderMetrics {
    static let startOffset: CGFloat = 0
    static let collapseDistance: CGFloat = 220
    static let minimumPublishedOffsetDelta: CGFloat = 1.0

    static func progress(for scrollOffset: CGFloat) -> CGFloat {
        guard scrollOffset.isFinite else {
            return 0
        }
        let rawProgress = (scrollOffset - startOffset) / collapseDistance
        return min(max(rawProgress, 0), 1)
    }

    static func presentationOffset(for scrollOffset: CGFloat) -> CGFloat {
        guard scrollOffset.isFinite else {
            return startOffset
        }
        return min(max(scrollOffset, startOffset), startOffset + collapseDistance)
    }

    static func shouldPublishPresentationOffset(_ offset: CGFloat, previous: CGFloat) -> Bool {
        if abs(offset - previous) >= minimumPublishedOffsetDelta {
            return true
        }
        let collapsedOffset = startOffset + collapseDistance
        if offset == startOffset, previous != startOffset {
            return true
        }
        if offset == collapsedOffset, previous != collapsedOffset {
            return true
        }
        return false
    }

    static func phase(for scrollOffset: CGFloat) -> BookDetailScrollHeroPhase {
        guard scrollOffset.isFinite else {
            return .expanded
        }
        if scrollOffset <= startOffset {
            return .expanded
        }
        if scrollOffset >= startOffset + collapseDistance {
            return .collapsed
        }
        return .collapsing
    }
}

private struct BookDetailScrollOffsetReader: NSViewRepresentable {
    let bookID: LibraryBook.ID
    let onOffsetChange: (CGFloat) -> Void

    func makeNSView(context: Context) -> ObserverView {
        ObserverView(bookID: bookID, onOffsetChange: onOffsetChange)
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.bookID = bookID
        nsView.onOffsetChange = onOffsetChange
        nsView.attachToNearestScrollViewIfNeeded()
    }

    final class ObserverView: NSView {
        var bookID: LibraryBook.ID
        var onOffsetChange: (CGFloat) -> Void
        private weak var observedScrollView: NSScrollView?
        private let boundsObserverToken = NotificationObserverToken()
        private var offsetCoalescerState = BookDetailScrollOffsetCoalescer.State()

        init(bookID: LibraryBook.ID, onOffsetChange: @escaping (CGFloat) -> Void) {
            self.bookID = bookID
            self.onOffsetChange = onOffsetChange
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                self?.attachToNearestScrollViewIfNeeded()
            }
        }

        override func removeFromSuperview() {
            stopObserving(reason: "removeFromSuperview")
            super.removeFromSuperview()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil {
                stopObserving(reason: "windowDetach")
            }
            super.viewWillMove(toWindow: newWindow)
        }

        func attachToNearestScrollViewIfNeeded() {
            guard let scrollView = nearestScrollView() else {
                return
            }
            guard scrollView !== observedScrollView else {
                publishOffset(from: scrollView)
                return
            }

            stopObserving(reason: "reattach")
            observedScrollView = scrollView
            scrollView.contentView.postsBoundsChangedNotifications = true
            boundsObserverToken.observer = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification,
                object: scrollView.contentView,
                queue: .main
            ) { [weak self, weak scrollView] _ in
                guard let self, let scrollView else {
                    return
                }
                MainActor.assumeIsolated {
                    self.publishOffset(from: scrollView)
                }
            }
            NavigationPerformanceTracer.bookDetailScrollObserverAttached(bookID: bookID)
            publishOffset(from: scrollView)
        }

        private func nearestScrollView() -> NSScrollView? {
            if let enclosingScrollView {
                return enclosingScrollView
            }

            var view: NSView? = superview
            while let candidate = view {
                if let scrollView = candidate as? NSScrollView {
                    return scrollView
                }
                view = candidate.superview
            }
            return nil
        }

        private func publishOffset(from scrollView: NSScrollView) {
            // Match BookDetailVerticalRestoration. With a transparent toolbar
            // the clip view's origin is negative when the book is at the top.
            scheduleOffsetPublish(max(scrollView.contentView.bounds.origin.y + scrollView.contentInsets.top, 0))
        }

        private func scheduleOffsetPublish(_ offset: CGFloat) {
            guard BookDetailScrollOffsetCoalescer.record(offset: offset, state: &offsetCoalescerState) == .schedule else {
                return
            }

            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                guard self.observedScrollView != nil,
                      let offset = BookDetailScrollOffsetCoalescer.flush(state: &self.offsetCoalescerState) else {
                    BookDetailScrollOffsetCoalescer.reset(state: &self.offsetCoalescerState)
                    return
                }
                self.onOffsetChange(offset)
            }
        }

        private func stopObserving(reason: String) {
            if boundsObserverToken.isActive {
                boundsObserverToken.clear()
                NavigationPerformanceTracer.bookDetailScrollObserverStopped(bookID: bookID, reason: reason)
            }
            observedScrollView = nil
            BookDetailScrollOffsetCoalescer.reset(state: &offsetCoalescerState)
        }
    }
}

private final class NotificationObserverToken {
    var observer: NSObjectProtocol?

    var isActive: Bool {
        observer != nil
    }

    func clear() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
    }

    deinit {
        clear()
    }
}

enum BookDetailAnchor: Hashable { case fileInfo, page(Int) }

private struct BookDetailScrollRequest: Equatable {
    let id = UUID()
    let anchor: BookDetailAnchor
}

private struct BookDetailScrollChrome<Content: View, Overlay: View>: View {
    let book: LibraryBook
    let visit: BookDetailVisit
    let isActive: Bool
    let loadingSections: Bool
    let title: String
    let titleMode: BookTitleDisplayMode
    let artwork: ArtworkTheme
    var themeColor: Color { Color(nsColor: artwork.accent) }
    let localizer: AppLocalizer
    let reading: BookDetailReadingStatus
    let actions: BookDetailHeroActions
    let scrollRequest: BookDetailScrollRequest
    let overlay: (CGSize) -> Overlay
    let onTagPillFramesChange: ([Tag.DatabaseID: CGRect]) -> Void
    let contentReplacementTransition: AnyTransition
    let contentReplacementAnimation: Animation?
    let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var titleHeightOverride: CGFloat = 0
    @State private var heroScrollOffset: CGFloat = 0
    @State private var heroOverflowOffset: CGFloat = 0
    @State private var scrollFrameState = BookDetailScrollFrameMetrics.State()
    @State private var scrollSummaryTask: Task<Void, Never>?

    init(
        book: LibraryBook,
        visit: BookDetailVisit,
        isActive: Bool,
        loadingSections: Bool,
        title: String,
        titleMode: BookTitleDisplayMode,
        artwork: ArtworkTheme,
        localizer: AppLocalizer,
        reading: BookDetailReadingStatus,
        actions: BookDetailHeroActions,
        scrollRequest: BookDetailScrollRequest,
        @ViewBuilder overlay: @escaping (CGSize) -> Overlay,
        onTagPillFramesChange: @escaping ([Tag.DatabaseID: CGRect]) -> Void,
        contentReplacementTransition: AnyTransition,
        contentReplacementAnimation: Animation?,
        @ViewBuilder content: () -> Content
    ) {
        self.book = book
        self.visit = visit
        self.isActive = isActive
        self.loadingSections = loadingSections
        self.title = title
        self.titleMode = titleMode
        self.artwork = artwork
        self.localizer = localizer
        self.reading = reading
        self.actions = actions
        self.scrollRequest = scrollRequest
        self.overlay = overlay
        self.onTagPillFramesChange = onTagPillFramesChange
        self.contentReplacementTransition = contentReplacementTransition
        self.contentReplacementAnimation = contentReplacementAnimation
        self.content = content()
    }

    var body: some View {
        // ScrollChrome 同时承担可折叠标题、背景色和 tag popover 坐标收集；
        // 这些几何状态集中在这里，避免正文子视图在滚动时各自触发昂贵布局。
        GeometryReader { proxy in
            let height = BookDetailHeroMotionMetrics.expandedCardHeight(
                titleColumnHeight: titleHeightOverride, containerWidth: proxy.size.width,
                hasEditions: actions.editions != nil
            )
            // Keep the whole expanded column reachable before collapsing a very tall title.
            let overflow = max(0, height + 2 * BookDetailHeroMotionMetrics.detailTopPadding - proxy.size.height)
            // On return the artwork can arrive after the first scroll layout.
            // Reserve the saved offset so AppKit doesn't clamp it to the shorter shell.
            let minimumScroll = max(overflow + BookDetailStickyHeaderMetrics.collapseDistance,
                                    loadingSections ? visit.verticalOffset : 0)
            let progress = BookDetailStickyHeaderMetrics.progress(for: heroScrollOffset)
            let collapseProgress: CGFloat = reduceMotion ? (progress < 0.5 ? 0 : 1) : progress
            let motion = tracedHeroLayout(
                bookID: book.id,
                containerWidth: proxy.size.width,
                progress: collapseProgress
            )

            ZStack(alignment: .top) {
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(spacing: 0) {
                            BookDetailScrollOffsetReader(bookID: book.id) { offset in
                                handleScrollOffset(offset, bookID: book.id, overflow: overflow)
                            }
                            .frame(width: 0, height: 0)

                            content
                                .padding(.horizontal, BookDetailHeroMotionMetrics.detailHorizontalPadding)
                                .padding(.top, BookDetailHeroMotionMetrics.detailTopPadding + height + 20)
                                .padding(.bottom, 36)
                                .frame(maxWidth: BookDetailHeroMotionMetrics.maxContentWidth, alignment: .top)
                                .frame(maxWidth: .infinity, minHeight: proxy.size.height + minimumScroll, alignment: .top)
                        }
                    }

                    .modifier(BookDetailVerticalRestoration(visit: visit, isActive: isActive))
                    .onChange(of: scrollRequest) {
                        let target = scrollRequest.anchor
                        withAnimation(reduceMotion ? nil : .default) {
                            scroll.scrollTo(target, anchor: target == .fileInfo ? .bottom : .center)
                        }
                    }
                }

                // The glass belongs to the visit. Only its contents change identity on a peer switch.
                ZStack(alignment: .topLeading) {
                    BookDetailHeroSurface(layout: motion)
                    BookDetailHero(
                        book: book, title: title, titleMode: titleMode, themeColor: themeColor,
                        layout: motion, reading: reading, actions: actions, onMeasure: updateTitleHeight
                    )
                    .id(book.id)
                    .transition(contentReplacementTransition)
                    .animation(contentReplacementAnimation, value: book.id)

                    // Keep the series scroll view alive across peer changes, separate
                    // from the body scroll view and the measured title column.
                    if let series = actions.series, let width = motion.seriesWidth,
                       motion.expandedControlsOpacity > 0 {
                        BookDetailSeriesDirectory(series: series)
                            .id(series.scope)
                            .frame(width: width, height: min(motion.expandedTitleHeight, 480))
                            .scaleEffect(motion.expandedScale, anchor: .topTrailing)
                            .opacity(motion.expandedControlsOpacity)
                            .offset(x: motion.cardFrame.maxX - BookDetailHeroMotionMetrics.heroInnerPadding - width,
                                    y: motion.titleFrame.minY)
                            .allowsHitTesting(isActive)
                            .transition(.identity)
                    }
                }
                .offset(y: -heroOverflowOffset * (1 - collapseProgress))
                .zIndex(3)

                overlay(proxy.size)
                    .zIndex(20)
            }
            .coordinateSpace(name: BookDetailTagCoordinateSpace.name)
            .onPreferenceChange(BookDetailTagPillFramePreferenceKey.self) { frames in
                onTagPillFramesChange(frames)
            }
            .background {
                ArtworkBackdrop(theme: artwork, usage: .detail)
                    .ignoresSafeArea(.container, edges: .top)
                    .animation(contentReplacementAnimation, value: book.id)
            }
        }
        .onDisappear {
            if BookDetailScrollResetPolicy.shouldResetScrollState(for: .disappear) {
                resetScrollState(bookID: book.id, flushSummary: true)
            }
        }
    }

    private func updateTitleHeight(_ height: CGFloat) {
        guard height != titleHeightOverride else { return }
        // Geometry feedback must not enqueue animations while AppKit is resizing.
        // User-initiated title changes animate at their source in cycleTitleMode().
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { titleHeightOverride = height }
    }

    private func handleScrollOffset(_ offset: CGFloat, bookID: LibraryBook.ID, overflow: CGFloat) {
        let heroPhase = BookDetailStickyHeaderMetrics.phase(for: offset)
        let result = NavigationPerformanceTracer.bookDetailScrollFrame(
            bookID: bookID,
            offset: offset,
            heroPhase: heroPhase,
            state: &scrollFrameState
        )

        let excess = min(max(0, offset), overflow)
        if excess != heroOverflowOffset { heroOverflowOffset = excess }
        updateHeroOffsetIfNeeded(offset - excess)

        if result.shouldScheduleSummary {
            scheduleScrollSummary(bookID: bookID)
        }
    }

    private func updateHeroOffsetIfNeeded(_ offset: CGFloat) {
        let presentationOffset = BookDetailStickyHeaderMetrics.presentationOffset(for: offset)
        guard BookDetailStickyHeaderMetrics.shouldPublishPresentationOffset(
            presentationOffset,
            previous: heroScrollOffset
        ) else {
            return
        }

        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            heroScrollOffset = presentationOffset
        }
    }

    private func tracedHeroLayout(
        bookID: LibraryBook.ID,
        containerWidth: CGFloat,
        progress: CGFloat
    ) -> BookDetailHeroMotionMetrics.Layout {
        let startedAt = NavigationPerformanceTracer.heroLayoutWillMeasure()
        let layout = BookDetailHeroMotionMetrics.layout(
            containerWidth: containerWidth,
            progress: progress,
            expandedTitleColumnHeight: titleHeightOverride, hasEditions: actions.editions != nil,
            hasSeries: actions.series != nil
        )
        NavigationPerformanceTracer.heroLayoutDidMeasure(bookID: bookID, startedAt: startedAt)
        return layout
    }

    private func scheduleScrollSummary(bookID: LibraryBook.ID) {
        scrollSummaryTask?.cancel()
        scrollSummaryTask = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else {
                return
            }
            await MainActor.run {
                NavigationPerformanceTracer.bookDetailScrollDidPause(bookID: bookID, state: &scrollFrameState)
                scrollSummaryTask = nil
            }
        }
    }

    private func resetScrollState(bookID: LibraryBook.ID, flushSummary: Bool) {
        scrollSummaryTask?.cancel()
        scrollSummaryTask = nil
        if flushSummary {
            NavigationPerformanceTracer.bookDetailScrollDidPause(bookID: bookID, state: &scrollFrameState)
        } else {
            scrollFrameState.reset()
        }
        heroScrollOffset = 0
        heroOverflowOffset = 0
    }
}

enum BookDetailContentReplacementMotion {
    static let duration = 0.18
    static let animation = Animation.easeInOut(duration: duration)

    @MainActor
    static var transition: AnyTransition {
        .opacity.combined(with: .scale(scale: 0.995))
    }
}

enum BookDetailExternalTransitionShellPolicy {
    static let initialContentReplacementAnimationPolicy: LibraryRouteBackingActivationAnimationPolicy = .disabledAnimation
    static let initialContentReplacementTransitionStyle: LibraryRouteTransitionStyle = .identity

    static func shouldSuppressContentReplacementMotion(
        usesExternalTransitionShell: Bool,
        hasConsumedExternalTransitionShell: Bool
    ) -> Bool {
        usesExternalTransitionShell && !hasConsumedExternalTransitionShell
    }
}

enum BookDetailReplacementPolicy {
    static let mainContentTransitionStyle: LibraryRouteTransitionStyle = .identity
    static let contentCrossfadeDuration = BookDetailContentReplacementMotion.duration
    static let contentCrossfadeAnimation = Animation.easeInOut(duration: contentCrossfadeDuration)

    static func shouldClearDisplayTags(for event: BookDetailScrollLifecycleEvent) -> Bool {
        event != .bookChanged
    }

    static func deferredSectionsBookIDAfterBookChange(
        mountedBookID: LibraryBook.ID?,
        nextBookID: LibraryBook.ID
    ) -> LibraryBook.ID? {
        mountedBookID == nil ? nil : nextBookID
    }

    static func shouldShowDeferredSections(mountedBookID: LibraryBook.ID?) -> Bool {
        mountedBookID != nil
    }
}

enum BookDetailThemeColorPolicy {
    static let safeFallbackColor = NSColor(srgbRed: 0.54, green: 0.64, blue: 0.68, alpha: 1)
    static let backgroundCrossfadeDuration = BookDetailContentReplacementMotion.duration
    static let backgroundCrossfadeAnimation = Animation.easeInOut(duration: backgroundCrossfadeDuration)

    static func displayColor(
        resolvedColor: NSColor?,
        cachedColor: NSColor?,
        currentStableColor: NSColor?
    ) -> NSColor {
        resolvedColor ?? cachedColor ?? currentStableColor ?? safeFallbackColor
    }

    static func stableResolvedColor(cachedColor: NSColor?) -> NSColor {
        cachedColor ?? safeFallbackColor
    }
}

enum BookDetailTitleModeMotion {
    static let animation = Animation.easeInOut(duration: 0.18)
}

enum BookDetailTitleModeHint {
    static func titleKey(for mode: BookTitleDisplayMode) -> L10nKey {
        mode.titleKey
    }
}

enum BookDetailReadingActionPolicy {
    static func titleKey(for readingState: BookReadingState?) -> L10nKey {
        guard let readingState, readingState.currentPageIndex > 0, !readingState.isCompleted else {
            return .readerStart
        }
        return .readerContinue
    }

    static func initialPage(for readingState: BookReadingState?) -> Int {
        guard let readingState, !readingState.isCompleted else {
            return 0
        }
        return max(readingState.currentPageIndex, 0)
    }
}

enum BookDetailScrollLifecycleEvent {
    case bookChanged
    case disappear
}

enum BookDetailScrollResetPolicy {
    static func shouldResetScrollState(for event: BookDetailScrollLifecycleEvent) -> Bool {
        event == .disappear
    }
}

private struct BookDetailSection<Content: View>: View {
    let title: String
    let systemImage: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage)
                .font(.headline)

            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .detailGlassSurface(cornerRadius: 12, material: .regularMaterial)
        .detailHoverSurface(cornerRadius: 12)
    }
}

private struct TagPillCloud: View {
    let bookID: LibraryBook.ID
    let tags: [TagDisplaySummary]
    let themeColor: Color
    let isCompact: Bool
    let localizer: AppLocalizer
    let onSelectTag: (TagDisplaySummary) -> Void
    let onToggleFollowed: (TagDisplaySummary) -> Void
    let onRequestExplanation: (TagDisplaySummary) -> Void
    let onClearExplanation: (TagDisplaySummary) -> Void

    var body: some View {
        BookDetailTagFlowLayout(spacing: isCompact ? 6 : 8, lineSpacing: isCompact ? 6 : 8) {
            ForEach(tags) { tag in
                BookDetailTagPill(
                    bookID: bookID,
                    tag: tag,
                    themeColor: themeColor,
                    isCompact: isCompact,
                    localizer: localizer,
                    onSelect: { onSelectTag(tag) },
                    onToggleFollowed: { onToggleFollowed(tag) },
                    onRequestExplanation: { onRequestExplanation(tag) },
                    onClearExplanation: { onClearExplanation(tag) }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BookDetailTagFlowLayout: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposedWidth = proposal.width ?? .infinity
        let rows = rows(for: subviews, proposedWidth: proposedWidth)
        let width = proposal.width ?? rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let rows = rows(for: subviews, proposedWidth: bounds.width)
        var y = bounds.minY

        for row in rows {
            var x = bounds.minX
            for item in row.items {
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y),
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private func rows(for subviews: Subviews, proposedWidth: CGFloat) -> [BookDetailTagFlowMetrics.Row] {
        let items = subviews.indices.map { index in
            BookDetailTagFlowMetrics.Item(index: index, size: subviews[index].sizeThatFits(.unspecified))
        }
        return BookDetailTagFlowMetrics.rows(
            for: items,
            availableWidth: proposedWidth,
            spacing: spacing
        )
    }
}

enum BookDetailTagFlowMetrics {
    struct Item {
        let index: Int
        let size: CGSize
    }

    struct Row {
        var items: [Item] = []
        var width: CGFloat = 0
        var height: CGFloat = 0

        mutating func append(_ item: Item, spacing: CGFloat) {
            width = items.isEmpty ? item.size.width : width + spacing + item.size.width
            height = max(height, item.size.height)
            items.append(item)
        }
    }

    static func rows(for items: [Item], availableWidth: CGFloat, spacing: CGFloat) -> [Row] {
        let maxWidth = availableWidth.isFinite ? Swift.max(availableWidth, 0) : .infinity
        var rows: [Row] = []
        var current = Row()

        for item in items {
            let proposedWidth = current.items.isEmpty ? item.size.width : current.width + spacing + item.size.width
            if proposedWidth > maxWidth, !current.items.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.append(item, spacing: spacing)
        }

        if !current.items.isEmpty {
            rows.append(current)
        }

        return rows
    }
}

private struct GroupedTagSections: View {
    let bookID: LibraryBook.ID
    let groups: [BookDetailTagGroup]
    let themeColor: Color
    let localizer: AppLocalizer
    let isCompact: Bool
    let onSelectTag: (TagDisplaySummary) -> Void
    let onToggleFollowed: (TagDisplaySummary) -> Void
    let onRequestExplanation: (TagDisplaySummary) -> Void
    let onClearExplanation: (TagDisplaySummary) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 10 : 12) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                if index > 0 {
                    Divider()
                }

                VStack(alignment: .leading, spacing: isCompact ? 7 : 9) {
                    Text(title(for: group.namespace))
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)

                    TagPillCloud(
                        bookID: bookID,
                        tags: group.tags,
                        themeColor: themeColor,
                        isCompact: isCompact,
                        localizer: localizer,
                        onSelectTag: onSelectTag,
                        onToggleFollowed: onToggleFollowed,
                        onRequestExplanation: onRequestExplanation,
                        onClearExplanation: onClearExplanation
                    )
                }
            }
        }
    }

    private func title(for namespace: String) -> String {
        switch namespace {
        case "artist":
            return localizer.string(.tagNamespaceArtist)
        case "group":
            return localizer.string(.tagNamespaceGroup)
        case "parody":
            return localizer.string(.tagNamespaceParody)
        case "character":
            return localizer.string(.tagNamespaceCharacter)
        case "female":
            return localizer.string(.tagNamespaceFemale)
        case "male":
            return localizer.string(.tagNamespaceMale)
        case "mixed":
            return localizer.string(.tagNamespaceMixed)
        case "location":
            return localizer.string(.tagNamespaceLocation)
        case "other":
            return localizer.string(.tagNamespaceOther)
        default:
            return namespace
        }
    }
}

private struct BookDetailTagPill: View {
    @Environment(\.bookDetailManagement) private var management
    let bookID: LibraryBook.ID
    let tag: TagDisplaySummary
    let themeColor: Color
    let isCompact: Bool
    let localizer: AppLocalizer
    let onSelect: () -> Void
    let onToggleFollowed: () -> Void
    let onRequestExplanation: () -> Void
    let onClearExplanation: () -> Void

    @State private var isHovering = false
    @State private var hoverTask: Task<Void, Never>?

    private var hasExplanation: Bool {
        tag.effectiveIntro?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    private var showsStar: Bool {
        tag.isFollowed || isHovering
    }

    private var starWidth: CGFloat {
        if showsStar {
            return isCompact ? 16 : 18
        }
        return 0
    }

    var body: some View {
        HStack(spacing: showsStar ? 5 : 0) {
            Button {
                onToggleFollowed()
            } label: {
                Image(systemName: tag.isFollowed ? "heart.fill" : "heart")
                    .font(isCompact ? .caption2 : .caption)
                    .foregroundStyle(tag.isFollowed ? .red : .secondary)
                    .frame(width: starWidth, height: isCompact ? 14 : 16)
                    .opacity(showsStar ? 1 : 0)
                    .clipped()
            }
            .buttonStyle(.plain)
            .help(localizer.string(tag.isFollowed ? .tagUnfollow : .tagFollow))
            .accessibilityHidden(!showsStar)

            Button {
                onSelect()
            } label: {
                Text(tag.displayText)
                    .font(isCompact ? .caption : .callout)
                    .fontWeight(.medium)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("book.tag.\(tag.id)")
            .help("\(localizer.string(WorkCreatorKind(rawValue: tag.namespace) == nil ? .searchBooks : .view)) · \(tag.rawValue)")
        }
        .padding(.horizontal, isCompact ? 8 : 10)
        .padding(.vertical, isCompact ? 5 : 7)
        .background(themeColor.opacity(isHovering ? 0.18 : 0.12), in: Capsule())
        .overlay {
            Capsule()
                .stroke(themeColor.opacity(isHovering ? 0.38 : 0.22), lineWidth: 1)
        }
        .contentShape(Capsule())
        .brightness(isHovering ? 0.035 : 0)
        .scaleEffect(isHovering ? 1.045 : 1)
        .shadow(color: themeColor.opacity(isHovering ? 0.16 : 0), radius: isHovering ? 8 : 0, x: 0, y: 4)
        .animation(.snappy(duration: 0.16), value: isHovering)
        .animation(.snappy(duration: 0.16), value: tag.isFollowed)
        .onHover { hovering in
            isHovering = hovering
            hovering ? NSCursor.pointingHand.set() : NSCursor.arrow.set()
            hovering ? scheduleExplanation() : hideExplanation()
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: BookDetailTagPillFramePreferenceKey.self,
                    value: [tag.id: proxy.frame(in: .named(BookDetailTagCoordinateSpace.name))]
                )
            }
        }
        .contextMenu {
            if let management, tag.id > 0, WorkCreatorKind(rawValue: tag.namespace) != nil {
                Button(localizer.string(.relManage), systemImage: "link") {
                    management.open(bookID, .relationship(tag.id))
                }
            }
            Button(localizer.string(tag.isFollowed ? .tagUnfollow : .tagFollow)) {
                onToggleFollowed()
            }
        }
        .onDisappear {
            hideExplanation()
        }
    }

    private func scheduleExplanation() {
        guard hasExplanation else {
            return
        }

        hoverTask?.cancel()
        hoverTask = Task {
            try? await Task.sleep(for: .milliseconds(TagHoverExplanationDelay.defaultMilliseconds))
            guard !Task.isCancelled else {
                return
            }

            await MainActor.run {
                if TagHoverExplanationDelay.shouldShow(
                    elapsedMilliseconds: TagHoverExplanationDelay.defaultMilliseconds,
                    isHovering: isHovering,
                    hasIntro: hasExplanation
                ) {
                    onRequestExplanation()
                }
            }
        }
    }

    private func hideExplanation() {
        hoverTask?.cancel()
        hoverTask = nil
        onClearExplanation()
    }
}

private struct ActiveTagExplanation: Identifiable, Equatable {
    let tag: TagDisplaySummary

    var id: Tag.DatabaseID {
        tag.id
    }
}

struct BookDetailSessionToken: Equatable {
    static let inactive = BookDetailSessionToken(bookID: nil, revision: 0)

    let bookID: LibraryBook.ID?
    let revision: Int

    func matches(bookID: LibraryBook.ID) -> Bool {
        self.bookID == bookID
    }

    func next(bookID: LibraryBook.ID) -> BookDetailSessionToken {
        BookDetailSessionToken(bookID: bookID, revision: revision + 1)
    }

    func nextInactive() -> BookDetailSessionToken {
        BookDetailSessionToken(bookID: nil, revision: revision + 1)
    }
}

enum BookDetailTagCoordinateSpace {
    static let name = "BookDetailTagCoordinateSpace"
}

struct BookDetailTagPillFramePreferenceKey: PreferenceKey {
    static let defaultValue: [Tag.DatabaseID: CGRect] = [:]

    static func reduce(
        value: inout [Tag.DatabaseID: CGRect],
        nextValue: () -> [Tag.DatabaseID: CGRect]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct BookDetailTagExplanationOverlay: View {
    let explanation: ActiveTagExplanation
    let anchorFrame: CGRect
    let containerSize: CGSize
    let localizer: AppLocalizer

    @State private var popoverSize = CGSize(width: 320, height: 180)

    private let gap: CGFloat = 20
    private let margin: CGFloat = 16

    private var availableAboveHeight: CGFloat {
        max(anchorFrame.minY - margin - gap, 0)
    }

    private var availableBelowHeight: CGFloat {
        max(containerSize.height - anchorFrame.maxY - margin - gap, 0)
    }

    private var showsBelow: Bool {
        if availableAboveHeight >= popoverSize.height {
            return false
        }
        if availableBelowHeight >= popoverSize.height {
            return true
        }
        return availableBelowHeight > availableAboveHeight
    }

    private var maxOriginX: CGFloat {
        max(margin, containerSize.width - popoverSize.width - margin)
    }

    private var maxOriginY: CGFloat {
        max(margin, containerSize.height - popoverSize.height - margin)
    }

    private var originX: CGFloat {
        let preferred = anchorFrame.midX - popoverSize.width / 2
        return min(max(preferred, margin), maxOriginX)
    }

    private var originY: CGFloat {
        let preferred = showsBelow
            ? anchorFrame.maxY + gap
            : anchorFrame.minY - popoverSize.height - gap
        return min(max(preferred, margin), maxOriginY)
    }

    var body: some View {
        TagExplanationPopover(tag: explanation.tag, localizer: localizer)
            .allowsHitTesting(false)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(.white.opacity(0.16), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 8)
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(
                        key: BookDetailTagExplanationSizePreferenceKey.self,
                        value: proxy.size
                    )
                }
            }
            .onPreferenceChange(BookDetailTagExplanationSizePreferenceKey.self) { size in
                popoverSize = size
            }
            .position(
                x: originX + popoverSize.width / 2,
                y: originY + popoverSize.height / 2
            )
    }
}

private struct BookDetailTagExplanationSizePreferenceKey: PreferenceKey {
    static let defaultValue = CGSize(width: 320, height: 180)

    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        value = nextValue()
    }
}

private struct TagExplanationPopover: View {
    let tag: TagDisplaySummary
    let localizer: AppLocalizer

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(localizer.string(.tagExplanation))
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text(tag.displayText)
                    .font(.callout)
                    .fontWeight(.semibold)
                Text("\(namespaceTitle): \(tag.namespace)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("\(localizer.string(.tagRawValue)): \(tag.rawValue)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let intro = tag.effectiveIntro?.trimmingCharacters(in: .whitespacesAndNewlines), !intro.isEmpty {
                Text(intro)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !tag.translationLinks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(localizer.string(.tagLinks))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(tag.translationLinks.prefix(3), id: \.self) { link in
                        Text(link)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 320, alignment: .leading)
    }

    private var namespaceTitle: String {
        switch tag.namespace {
        case "artist": return localizer.string(.tagNamespaceArtist)
        case "group": return localizer.string(.tagNamespaceGroup)
        case "parody": return localizer.string(.tagNamespaceParody)
        case "character": return localizer.string(.tagNamespaceCharacter)
        case "female": return localizer.string(.tagNamespaceFemale)
        case "male": return localizer.string(.tagNamespaceMale)
        case "mixed": return localizer.string(.tagNamespaceMixed)
        case "location": return localizer.string(.tagNamespaceLocation)
        case "other": return localizer.string(.tagNamespaceOther)
        default: return tag.namespace
        }
    }
}

private extension View {
    func detailHoverSurface(
        cornerRadius: CGFloat = 12,
        scale: CGFloat = 1.01
    ) -> some View {
        modifier(BookDetailHoverSurfaceModifier(cornerRadius: cornerRadius, scale: scale))
    }

    @ViewBuilder
    func detailGlassSurface(
        cornerRadius: CGFloat,
        material: Material,
        interactive: Bool = false
    ) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(
                interactive ? .regular.interactive() : .regular,
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        } else {
            background(material, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .stroke(.white.opacity(0.16), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.05), radius: 14, x: 0, y: 6)
        }
    }
}

private struct BookDetailHoverSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    let scale: CGFloat
    @State private var isHovering = false

    func body(content: Content) -> some View {
        content
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .brightness(isHovering ? 0.025 : 0)
            .scaleEffect(isHovering ? scale : 1)
            .shadow(color: .black.opacity(isHovering ? 0.08 : 0), radius: isHovering ? 10 : 0, x: 0, y: 5)
            .animation(.snappy(duration: 0.16), value: isHovering)
            .onHover { hovering in
                isHovering = hovering
            }
    }
}

/// Book commands are bound to the displayed edition by both the window
/// toolbar and the detail page. The editor presenter belongs to this window.
@MainActor
struct BookDetailMaintenanceActions {
    let store: ReadingStore
    let metadataConfiguration: GalleryMetadataFetchConfiguration
    let localizer: AppLocalizer
    let metadataEditorPresenter: BookMetadataEditorWindowPresenter

    private func canFetchMetadata(for book: LibraryBook) -> Bool {
        book.hash.range(of: #"^[A-Fa-f0-9]{40}$"#, options: .regularExpression) != nil
    }

    func canFetchMetadataCommand(for book: LibraryBook) -> Bool {
        !store.catalog.isFetchingMetadata
            && !store.catalog.metadataBatchProgress.isActive
            && canFetchMetadata(for: book)
    }

    var canRescanCoverCommand: Bool {
        !store.catalog.isRescanningCover && !store.catalog.isScanning && !store.catalog.isDeletingBook
    }

    func fetchMetadata(for book: LibraryBook) {
        Task {
            await store.catalog.fetchMetadata(
                for: book,
                configuration: metadataConfiguration,
                localizer: localizer
            )
        }
    }

    func editMetadata(for book: LibraryBook) {
        metadataEditorPresenter.show(
            book: book,
            store: store.catalog,
            metadataConfiguration: metadataConfiguration,
            localizer: localizer
        )
    }

    func rescanCover(for book: LibraryBook) {
        store.catalog.rescanCover(for: book, localizer: localizer)
    }

}
