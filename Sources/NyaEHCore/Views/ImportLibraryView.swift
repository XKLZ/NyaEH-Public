// 本文件组合导入仪表盘与原始记录收件箱，业务操作继续由 CatalogStore 执行。

import AppKit
import SwiftUI

struct ImportLibraryView: View {
    @Bindable var store: TaskCenterStore
    @Bindable var preferences: AppPreferences
    let metadataBatchConfiguration: MetadataBatchConfiguration
    let titleDisplayMode: BookTitleDisplayMode
    @Binding var pageSize: Int
    let localizer: AppLocalizer
    let onSelect: (LibraryDisplayItem) -> Void
    let onSearchArrivals: (BookSearchFilters) -> Void
    let onOpenVersionReview: () -> Void
    let onOpenCollectionReview: () -> Void
    var windowHistory: Binding<Bool>? = nil

    @SceneStorage("importLibrary.searchText") private var searchText = ""
    @SceneStorage("importLibrary.inboxFilter") private var inboxFilterRawValue = ImportInboxFilter.pending.rawValue
    @State private var standaloneHistory = false
    private var history: Binding<Bool> { windowHistory ?? $standaloneHistory }
    @State private var libraryRootError: L10nKey?
    @State private var pendingScrollTarget: String?
    @State private var expandedReviewID: Int64?
    @State private var reviewDrafts = ImportInlineReviewDrafts()
    @State private var historicalBatchID: Int64?
    @State private var historicalMembers: [ImportReviewMember] = []
    @State private var loadedHistoryID: Int64?
    @State private var historyError: String?
    @State private var page = 1
    @State private var retryItem: ImportPipelineItem?
    @State private var retryGalleryURL = ""
    @State private var showsInvalidClipboardURLAlert = false
    @State private var paginationFooterHeight = ImportLibraryFloatingMetrics.defaultFooterHeight

    private var pipelineItemsByBookID: [LibraryBook.DatabaseID: ImportPipelineItem] {
        store.catalog.importPipelineSnapshot.itemsByBookID
    }

    private var inboxBooks: [LibraryBook] {
        ImportLibraryPresentation.inboxBooks(
            books: store.catalog.books,
            itemsByBookID: pipelineItemsByBookID
        )
    }

    private var inboxFilter: ImportInboxFilter {
        ImportInboxFilter(rawValue: inboxFilterRawValue) ?? .pending
    }

    private var liveReviewMembers: [Int64: ImportReviewMember] {
        guard activeMetadataBatch != nil else { return [:] }
        return Dictionary(uniqueKeysWithValues: store.catalog.importReviewMembers.map { ($0.bookID, $0) })
    }

    private var filteredBooks: [LibraryBook] {
        ImportLibraryPresentation.filteredBooks(
            inboxBooks,
            itemsByBookID: pipelineItemsByBookID,
            query: searchText,
            filter: inboxFilter,
            reviewMembers: liveReviewMembers
        )
    }

    private var clampedPage: Int {
        Pagination.clampedPage(page, itemCount: filteredBooks.count, pageSize: pageSize)
    }

    private var pageBooks: [LibraryBook] {
        Pagination.pageItems(filteredBooks, page: clampedPage, pageSize: pageSize)
    }

    private var showsPaginationFooter: Bool {
        ImportLibraryPresentation.showsPaginationFooter(
            loadError: activeMetadataBatch == nil ? store.catalog.loadError : nil,
            filteredCount: filteredBooks.count
        )
    }

    private var workflowPresentation: ImportWorkflowPresentation {
        ImportWorkflowPresentation.make(
            hasLibraryRoot: preferences.libraryRootPath != nil,
            hasCompletedScan: preferences.lastLibraryScanCompletedAt != nil,
            isScanning: store.catalog.isScanning,
            batch: store.catalog.importPipelineSnapshot.activeBatch,
            isProcessing: store.catalog.isProcessingImportPipeline,
            inboxIsEmpty: inboxBooks.isEmpty
        )
    }

    var body: some View {
        pageLayers
        .toolbar {
            if windowHistory == nil {
                ToolbarItem(placement: MainWindowToolbarLayout.actionPlacement) {
                    Button { history.wrappedValue = true } label: {
                        Label(localizer.string(.reviewHistory), systemImage: "clock.arrow.circlepath")
                    }
                    .help(localizer.string(.reviewHistory))
                    .accessibilityIdentifier("import-history")
                }
            }
        }
        .sheet(isPresented: history) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(localizer.string(.reviewHistory)).font(.title2.bold())
                    Spacer()
                    Button(localizer.string(.close)) { history.wrappedValue = false }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("import-close-history")
                }.padding()
                Divider()
                historyPage
            }
            .frame(minWidth: 640, idealWidth: 860, minHeight: 400, idealHeight: 560)
        }
        .onChange(of: activeMetadataBatch?.id) { _, batchID in
            expandedReviewID = nil
            if batchID == nil { reviewDrafts.reset() }
        }
        .navigationTitle(localizer.string(.importLibrary))
        .overlay(alignment: .topTrailing) {
            OrganizationSaveStatusView(store: store.catalog, localizer: localizer)
                .padding(12)
        }
        .onPreferenceChange(ImportPaginationFooterHeightPreferenceKey.self) { height in
            guard height > 0 else { return }
            paginationFooterHeight = height
        }
        .onChange(of: filteredBooks.count) { _, _ in
            page = clampedPage
        }
        .onChange(of: pageSize) { _, _ in
            page = 1
        }
        .task {
            store.catalog.reloadImportPipeline()
        }
        .sheet(item: $retryItem) { item in
            ImportPipelineRetrySheet(
                galleryURL: $retryGalleryURL,
                localizer: localizer,
                onCancel: { retryItem = nil },
                onSubmit: {
                    let url = retryGalleryURL.trimmingCharacters(in: .whitespacesAndNewlines)
                    store.catalog.retryImportPipelineItem(item, preferredGalleryURL: url.isEmpty ? nil : url)
                    retryItem = nil
                }
            )
        }
        .alert(
            localizer.string(.importRetryFromClipboard),
            isPresented: $showsInvalidClipboardURLAlert
        ) {} message: {
            Text(localizer.string(.importClipboardGalleryURLInvalid))
        }
    }

    private var activeMetadataBatch: ImportPipelineBatch? {
        guard let batch = store.catalog.importPipelineSnapshot.activeBatch, batch.stage == .metadata else { return nil }
        return batch
    }

    @ViewBuilder private var historyPage: some View {
        let timeline = ImportHistoryTimeline(store.catalog.importReviewHistory)
        let active = store.catalog.importPipelineSnapshot.activeBatch?.id
        if let batch = timeline.selection(remembered: historicalBatchID, active: active) {
            VStack(alignment: .leading, spacing: 0) {
                ImportBatchTimeline(timeline: timeline, selection: batch.id, localizer: localizer) { historicalBatchID = $0 }
                Divider()
                if batch.id == active {
                    historyDetails(batch, members: store.catalog.importReviewMembers)
                } else {
                    Group {
                        if loadedHistoryID != batch.id { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
                        else if let historyError {
                            Text(historyError).foregroundStyle(.red).textSelection(.enabled).padding()
                        } else {
                            historyDetails(batch, members: historicalMembers)
                        }
                    }
                    .task(id: batch) {
                        do {
                            historicalMembers = try store.catalog.historyMembers(batchID: batch.id)
                            historyError = nil
                        } catch {
                            historicalMembers = []
                            historyError = error.localizedDescription
                        }
                        loadedHistoryID = batch.id
                    }
                }
            }
            .onChange(of: batch.id, initial: true) { _, id in historicalBatchID = id }
        } else {
            ContentUnavailableView(localizer.string(.reviewNoHistory), systemImage: "clock")
        }
    }

    private func historyDetails(_ batch: ImportPipelineBatch, members: [ImportReviewMember]) -> some View {
        ImportBatchHistoryView(batch: batch, members: members, localizer: localizer,
                               proxy: metadataBatchConfiguration.fetchConfiguration.proxySettings) { dates in
            history.wrappedValue = false
            onSearchArrivals(dates)
        }
        .id(batch.id)
    }

    private func confirmReview() {
        withRoot { root in
            store.catalog.confirmImportReview(rootURL: root, configuration: metadataBatchConfiguration,
                useCoverSimilarity: preferences.isCoverSimilarityVersionRecommendationEnabled,
                useSemanticSeriesSimilarity: preferences.isSemanticSeriesRecommendationEnabled,
                maximumCoverDistance: preferences.coverSimilarityMaximumDistance, localizer: localizer)
        }
    }

    private func showPendingReview() {
        searchText = ""
        inboxFilterRawValue = ImportInboxFilter.review.rawValue
        page = 1
        pendingScrollTarget = "import-inbox-header"
    }

    private func locateProcessingBook() {
        guard let id = store.catalog.processingImportBookID,
              let location = ImportLibraryPresentation.location(of: id, in: inboxBooks, itemsByBookID: pipelineItemsByBookID,
                  query: searchText, filter: inboxFilter, reviewMembers: liveReviewMembers, pageSize: pageSize)
        else { return }
        searchText = location.query
        inboxFilterRawValue = location.filter.rawValue
        page = location.page
        pendingScrollTarget = "import-book-\(id)"
    }

    private func withRoot(_ body: (URL) -> Void) {
        do {
            guard let root = try preferences.resolvedLibraryRootURL() else {
                libraryRootError = .libraryNotSelected
                return
            }
            libraryRootError = nil
            body(root)
        } catch {
            libraryRootError = .savedLibraryFolderUnavailable
        }
    }

    private var pageLayers: some View {
        ZStack(alignment: .top) {
            ScrollViewReader { reader in
                ScrollView { pageContent }
                    .task(id: pendingScrollTarget) {
                        guard let target = pendingScrollTarget else { return }
                        // Give the selected inbox page a layout pass before resolving its row anchor.
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        reader.scrollTo(target, anchor: target == "import-inbox-header" ? .top : .center)
                        pendingScrollTarget = nil
                    }
            }

            if showsPaginationFooter {
                VStack(spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(spacing: 0) {
                        paginationFooter
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: 1_440)
                    .padding(.horizontal, ImportLibraryFloatingMetrics.horizontalPadding)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, ImportLibraryFloatingMetrics.bottomPadding)
                }
                .zIndex(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pageContent: some View {
        LazyVStack(alignment: .leading, spacing: 18, pinnedViews: [.sectionHeaders]) {
            dashboard

            Section {
                inboxContent
            } header: {
                ImportInboxToolbar(
                    searchText: Binding(get: { searchText }, set: { value in
                        guard value != searchText else { return }
                        searchText = value
                        page = 1
                    }),
                    filter: Binding(get: { inboxFilter }, set: { value in
                        guard value != inboxFilter else { return }
                        inboxFilterRawValue = value.rawValue
                        page = 1
                    }),
                    reviewingBatch: activeMetadataBatch != nil,
                    filteredCount: filteredBooks.count,
                    totalCount: inboxBooks.count,
                    localizer: localizer
                )
                .id("import-inbox-header")
            }

            if showsPaginationFooter {
                Color.clear
                    .frame(height: paginationFooterHeight + ImportLibraryFloatingMetrics.contentGap)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: 1_440)
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var dashboard: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 0) {
                dashboardContent
            }
        } else {
            dashboardContent
        }
    }

    private var dashboardContent: some View {
        ViewThatFits(in: .horizontal) {
            Grid(alignment: .top, horizontalSpacing: 16) {
                GridRow(alignment: .top) {
                    workflowCard
                        .frame(minWidth: 480, maxWidth: .infinity)
                    settingsCard
                        .frame(minWidth: 360, idealWidth: 400, maxWidth: 440)
                }
            }

            VStack(alignment: .leading, spacing: 16) {
                workflowCard
                settingsCard
            }
        }
    }

    private var workflowCard: some View {
        ImportWorkflowCard(
            presentation: workflowPresentation,
            batch: store.catalog.importPipelineSnapshot.activeBatch,
            reviewMembers: activeMetadataBatch == nil ? nil : store.catalog.importReviewMembers,
            onShowPending: showPendingReview,
            processingBookID: store.catalog.processingImportBookID,
            onLocateProcessing: locateProcessingBook,
            pipelineMessage: store.catalog.importPipelineMessage,
            localizer: localizer,
            onPrimaryAction: performPrimaryAction
        )
    }

    private var settingsCard: some View {
        ImportSettingsCard(
            libraryRootPath: preferences.libraryRootPath,
            libraryRootError: libraryRootError,
            lastScanText: lastScanText,
            scanSummary: store.catalog.scanSummary,
            isScanning: store.catalog.isScanning,
            gallerySearchSite: $preferences.gallerySearchSite,
            localizer: localizer,
            onSelectLibrary: chooseLibraryRoot,
            onScan: scanLibrary
        )
    }

    @ViewBuilder
    private var inboxContent: some View {
        if let loadError = store.catalog.loadError, store.catalog.organizationSaveError == nil, activeMetadataBatch != nil {
            Label(loadError, systemImage: "exclamationmark.triangle").foregroundStyle(.red).textSelection(.enabled)
        }
        if let loadError = store.catalog.loadError, store.catalog.organizationSaveError == nil, activeMetadataBatch == nil {
            ImportInboxEmptyState(
                title: localizer.string(.unknown),
                description: loadError,
                systemImage: "exclamationmark.triangle"
            )
        } else if inboxBooks.isEmpty {
            ImportInboxEmptyState(
                title: localizer.string(.noBooks),
                description: localizer.string(.importInboxEmptyDescription),
                systemImage: "checkmark.circle"
            )
        } else if filteredBooks.isEmpty {
            ImportInboxEmptyState(
                title: localizer.string(.importInboxNoResults),
                description: localizer.string(.importInboxNoResultsDescription),
                systemImage: "line.3.horizontal.decrease.circle"
            )
        } else {
            let liveMembers = liveReviewMembers
            ForEach(pageBooks) { book in
                if let id = book.databaseID, let member = liveMembers[id] {
                    reviewRow(member, book: book)
                        .id("import-book-\(id)")
                } else {
                    inboxRow(book)
                }
            }
        }
    }

    private func reviewRow(_ member: ImportReviewMember, book: LibraryBook) -> some View {
        let expanded = expandedReviewID == member.bookID
        return ImportInlineReviewRow(member: member, draft: reviewDrafts.draft(for: member), isExpanded: expanded,
            editable: !store.catalog.isProcessingImportPipeline && !store.catalog.isDeletingBook && !member.isDeleted,
            processing: store.catalog.processingImportBookID == member.bookID,
            proxy: metadataBatchConfiguration.fetchConfiguration.proxySettings, localizer: localizer,
            onToggle: { expandedReviewID = expanded ? nil : member.bookID },
            onDecision: { choice in
                store.catalog.setImportDecision(member, decision: choice)
                if store.catalog.importReviewMembers.contains(where: { $0.bookID == member.bookID && $0.decision == choice && $0.isReady }) {
                    expandedReviewID = nil
                }
            },
            onSearch: { keyword, url in withRoot { root in
                store.catalog.searchImportMember(member, keyword: keyword, preferredURL: url,
                    rootURL: root, configuration: metadataBatchConfiguration)
            } },
            onPreview: { store.catalog.previewImportCandidate($0, member: member, configuration: metadataBatchConfiguration) },
            onLoadMore: { store.catalog.loadMoreImportCandidates(member, configuration: metadataBatchConfiguration) },
            onOpen: { open(book) })
    }

    private func inboxRow(_ book: LibraryBook) -> some View {
        ImportInboxBookRow(
            book: book,
            item: pipelineItem(for: book),
            titleDisplayMode: titleDisplayMode,
            localizer: localizer,
            isSavingOrganization: book.databaseID.map { store.catalog.savingOrganizationKeys.contains("book:\($0)") } ?? false,
            onOpen: { open(book) },
            onRetry: { beginRetry($0) },
            onCopyTitle: { copyTitle(book) },
            onRetryFromPasteboard: { retryFromPasteboard($0) },
            onSkipMetadata: { store.catalog.skipImportPipelineMetadata($0) },
            onResetRecommendations: { store.catalog.resetDismissedImportRecommendations(for: book) },
            onOpenVersionReview: { openVersionMembership(book) },
            onOpenCollectionReview: { openCollectionMembership(book) },
            onRemoveVersionMembership: { store.catalog.removeBookFromVersionGroup(book) },
            onRemoveCollectionMembership: { removeCollectionMembership(book) }
        )
    }

    private var paginationFooter: some View {
        FloatingPaginationPanel(
            page: $page,
            pageSize: $pageSize,
            itemCount: filteredBooks.count,
            localizer: localizer
        )
        .background {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ImportPaginationFooterHeightPreferenceKey.self,
                    value: proxy.size.height
                )
            }
        }
    }

    private func performPrimaryAction(_ action: ImportPipelinePrimaryAction) {
        switch action {
        case .continueIncomplete:
            withRoot { rootURL in
                store.catalog.startImportPipeline(
                    securityScopedRootURL: rootURL,
                    configuration: metadataBatchConfiguration,
                    useCoverSimilarity: preferences.isCoverSimilarityVersionRecommendationEnabled,
                    useSemanticSeriesSimilarity: preferences.isSemanticSeriesRecommendationEnabled,
                    maximumCoverDistance: preferences.coverSimilarityMaximumDistance,
                    localizer: localizer
                )
            }
        case .pause:
            store.catalog.pauseImportPipeline()
        case .confirmMetadataReview:
            confirmReview()
        case .openVersionReview:
            onOpenVersionReview()
        case .openCollectionReview:
            onOpenCollectionReview()
        case .none:
            break
        }
    }

    private func open(_ book: LibraryBook) {
        store.catalog.selectedBookID = book.id
        onSelect(.book(book))
    }

    private func beginRetry(_ item: ImportPipelineItem) {
        if let batch = activeMetadataBatch, batch.id == item.batchID,
           let member = liveReviewMembers[item.bookID] {
            expandedReviewID = item.bookID
            if let url = item.preferredGalleryURL { reviewDrafts.draft(for: member).input = url }
            return
        }
        retryGalleryURL = item.preferredGalleryURL ?? ""
        retryItem = item
    }

    private func copyTitle(_ book: LibraryBook) {
        let title = BookTitleFormatter.displayTitle(for: book, mode: titleDisplayMode)
        ImportTitleClipboard.copy(title)
    }

    private func retryFromPasteboard(_ item: ImportPipelineItem) {
        guard let galleryURL = ImportGalleryURLPasteboardReader.read(from: ImportTitleClipboard.pasteboard) else {
            showsInvalidClipboardURLAlert = true
            return
        }
        if let batch = activeMetadataBatch, batch.id == item.batchID,
           let member = store.catalog.importReviewMembers.first(where: { $0.bookID == item.bookID }) {
            expandedReviewID = member.bookID
            reviewDrafts.draft(for: member).input = galleryURL.absoluteString
            if !store.catalog.isProcessingImportPipeline {
                withRoot { root in
                    store.catalog.searchImportMember(member, keyword: nil, preferredURL: galleryURL.absoluteString,
                                                     rootURL: root, configuration: metadataBatchConfiguration)
                }
            }
        } else {
            store.catalog.retryImportPipelineItem(item, preferredGalleryURL: galleryURL.absoluteString)
        }
    }

    private func pipelineItem(for book: LibraryBook) -> ImportPipelineItem? {
        guard let bookID = book.databaseID else { return nil }
        return pipelineItemsByBookID[bookID]
    }

    private func openVersionMembership(_ book: LibraryBook) {
        if let versionGroupID = book.versionGroupID {
            store.catalog.selectedVersionGroupID = String(versionGroupID)
        }
        onOpenVersionReview()
    }

    private func openCollectionMembership(_ book: LibraryBook) {
        if let collectionID = book.collectionID {
            store.catalog.selectedCollectionID = String(collectionID)
        }
        onOpenCollectionReview()
    }

    private func removeCollectionMembership(_ book: LibraryBook) {
        guard let collectionID = book.collectionID,
              let collection = store.catalog.collection(id: String(collectionID)) else {
            return
        }
        store.catalog.removeBook(book, from: collection)
    }

    private var lastScanText: String {
        guard let milliseconds = preferences.lastLibraryScanCompletedAt else {
            return localizer.string(.neverScanned)
        }
        return Date(timeIntervalSince1970: Double(milliseconds) / 1_000)
            .formatted(date: .abbreviated, time: .shortened)
    }

    private func chooseLibraryRoot() {
        guard store.catalog.canChooseLibraryRoot else {
            libraryRootError = .filesBusy
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = localizer.string(.selectLibrary)

        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let sameFolder = preferences.libraryRootURL?.standardizedFileURL.path == url.standardizedFileURL.path
            try preferences.setLibraryRoot(url: url)
            libraryRootError = nil
            if !sameFolder {
                preferences.lastLibraryScanCompletedAt = nil
                store.catalog.scanSummary = nil
            }
        } catch {
            store.catalog.loadError = error.localizedDescription
        }
    }

    private func scanLibrary() {
        guard let rootURL = preferences.libraryRootURL else { libraryRootError = .libraryNotSelected; return }
        libraryRootError = nil
        store.catalog.scanLibrary(rootURL: rootURL, localizer: localizer) { _ in
            preferences.lastLibraryScanCompletedAt = Timestamp.nowMilliseconds()
        }
    }
}

private enum ImportLibraryFloatingMetrics {
    static let horizontalPadding: CGFloat = 24
    static let bottomPadding: CGFloat = 16
    static let contentGap: CGFloat = 8
    static let defaultFooterHeight: CGFloat = 52
}

private struct ImportPaginationFooterHeightPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
