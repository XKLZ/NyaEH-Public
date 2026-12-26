import AppKit
import SwiftUI

struct CollectionManagementView: View {
    @Binding var requestedGroupID: String?
    var detailMemberID: LibraryBook.ID? = nil
    @Bindable var store: OrganizationStore
    let titleDisplayMode: BookTitleDisplayMode
    let isTagTranslationEnabled: Bool
    let isSemanticSeriesRecommendationEnabled: Bool
    @Binding var candidatePageSize: Int
    let localizer: AppLocalizer
    let onSelect: (LibraryBook) -> Void

    let browser: ManagementBrowserState
    let onOpenSeries: (BookCollection) -> Void
    let onOpenVersions: (String) -> Void
    @State private var memberAnchor: LibraryBook.ID?
    @State private var listPanel = ManagementPanelState()
    @State private var candidatePanel = ManagementPanelState()
    @State private var review = ManagementReviewState<SeriesRecommendationPreview>()
    @State private var collectionName = ""
    @State private var editingCollection: BookCollection?
    @FocusState private var isCollectionNameFocused: Bool
    @State private var seriesConflictConfirmation: SeriesConflictConfirmation?
    @State private var collectionToDelete: BookCollection?
    @State private var isDeleteConfirmationPresented = false
    @State private var deletionFollowUp: CollectionDeletionFollowUp?
    @State private var deletionSelectionChangedByUser = false
    @State private var memberSelection = CollectionMemberSelectionState()
    @State private var memberDrag: CollectionMemberDrag?
    @State private var dragLayout = SeriesDragLayout()
    @State private var autoScroll = 0
    @State private var memberDropTarget: CollectionMemberDropTarget?
    @State private var isMoveDestinationPresented = false
    @State private var movingMemberIDs: Set<LibraryBook.ID> = []

    private var selectedCollection: BookCollection? {
        store.catalog.selectedCollectionID.flatMap(store.catalog.collection(id:))
    }

    private var filteredCollections: [BookCollection] {
        _ = store.catalog.collectionOrderRevision
        let query = managementSearchToken(listPanel.regular.query)
        let matches = store.catalog.collections.filter { query.isEmpty || collectionMatchesSearch($0, query: query) }
        return browser.orderedGroups(matches, title: { $0.name }, count: { store.catalog.displayBooks(in: $0).count },
                                     recommendations: recommendationCount)
    }

    private func recommendationCount(_ collection: BookCollection) -> Int {
        collection.databaseID.flatMap { store.catalog.addToCollectionRecommendationCounts[$0] } ?? 0
    }

    private var selectedCollectionMemberBooks: [LibraryBook] {
        _ = store.catalog.collectionOrderRevision
        return selectedCollection.map(store.catalog.displayBooks(in:)) ?? []
    }

    var body: some View {
        splitContent
            .onChange(of: requestedGroupID, initial: true) { _, target in
                guard let target else { return }
                openCollection(target)
                requestedGroupID = nil
            }
    }

    private var splitContent: some View {
        ManagementWorkspace(browser: browser) {
            collectionListColumn.disabled(review.saving)
        } center: {
            if review.side != nil {
                reviewPanel
            } else {
                VStack(spacing: 0) {
                    OrganizationSaveStatusView(store: store.catalog, localizer: localizer)
                    memberColumn
                }
            }
        } right: {
            candidateColumn.disabled(review.saving)
        }
        .modifier(ManagementReviewNavigation(
            state: review, source: reviewSource, browser: browser,
            left: listPanel, right: candidatePanel, groupID: store.catalog.selectedCollectionID
        ))
        .sheet(isPresented: $isMoveDestinationPresented) {
            CollectionMoveDestinationSheet(
                collections: store.catalog.collections.filter { $0.id != selectedCollection?.id },
                localizer: localizer,
                onChoose: moveSelectedMembers
            )
        }
        .confirmationDialog(
            collectionToDelete.map { localizer.string(.deleteCollection) + " · " + $0.name } ?? localizer.string(.deleteCollection),
            isPresented: $isDeleteConfirmationPresented,
            titleVisibility: .visible
        ) {
            Button(localizer.string(.deleteCollection), role: .destructive) {
                confirmCollectionDeletion()
            }
            Button(localizer.string(.cancel), role: .cancel) {
                collectionToDelete = nil
            }
        } message: {
            if let collectionToDelete {
                Text(localizer.deleteCollectionConfirmation(name: collectionToDelete.name,
                    count: store.catalog.displayBooks(in: collectionToDelete).count))
            }
        }
        .confirmSeriesConflict($seriesConflictConfirmation, localizer: localizer)
        .background { Color(nsColor: .windowBackgroundColor).ignoresSafeArea(.container, edges: .top) }
        .navigationTitle(localizer.string(.collectionManagement))
        .onAppear {
            if let detailMemberID, let source = store.catalog.book(id: detailMemberID),
               let member = selectedCollectionMemberBooks.first(where: {
                   $0.id == detailMemberID || (source.versionGroupID != nil && source.versionGroupID == $0.versionGroupID)
               }) {
                listPanel.regular.anchor = selectedCollection?.id
                memberAnchor = member.id
                memberSelection.select(member.id, orderedIDs: selectedCollectionMemberBooks.map(\.id))
            }
            if detailMemberID == nil, review.side == nil, store.catalog.selectedCollectionID == nil {
                store.catalog.selectedCollectionID = filteredCollections.first?.id ?? store.catalog.collections.first?.id
            } else if let selectedCollection, let id = selectedCollection.databaseID,
                      recommendationCount(selectedCollection) != store.catalog.addToSelectedCollectionRecommendations.filter({
                   $0.recommendation.targetCollectionID == id
               }).count {
                store.catalog.reloadAddToSelectedCollectionRecommendationsAsync()
            }
            collectionName = selectedCollection?.name ?? ""
        }
        .onChange(of: store.catalog.selectedCollectionID) { _, newID in
            if let deletionFollowUp,
               store.catalog.collection(id: deletionFollowUp.deletedID) != nil,
               newID != deletionFollowUp.deletedID {
                deletionSelectionChangedByUser = true
            }
            listPanel.showingSuggestions = false
            candidatePanel.clearPosition()
            memberAnchor = nil
            memberSelection.clear()
            finishMemberDrag()
            isMoveDestinationPresented = false
            finishCollectionNameEdit()
            collectionName = selectedCollection?.name ?? ""
            store.catalog.reloadAddToSelectedCollectionRecommendationsAsync()
        }
        .onChange(of: store.catalog.collections.map(\.id)) { _, ids in
            reconcileCollectionDeletion(availableIDs: ids)
        }
        .onChange(of: store.catalog.savingOrganizationKeys) { _, keys in
            if let deletionFollowUp,
               !keys.contains("collection:\(deletionFollowUp.deletedID)"),
               store.catalog.collection(id: deletionFollowUp.deletedID) != nil {
                self.deletionFollowUp = nil
            }
        }
        .onChange(of: selectedCollectionMemberBooks.map(\.id)) { _, ids in
            memberSelection.retain(ids)
            if let memberDrag, memberDrag.order != ids {
                finishMemberDrag()
            }
        }
        .onDisappear {
            memberSelection.clear()
            finishMemberDrag()
            finishCollectionNameEdit()
            collectionToDelete = nil
            isDeleteConfirmationPresented = false
            deletionFollowUp = nil
            deletionSelectionChangedByUser = false
        }
    }

    private var reviewSource: ManagementReviewSource<SeriesRecommendationPreview> {
        ManagementReviewSource(
            ids: { side in
                (side == .left ? filteredCreateSuggestions : filteredAddSuggestions).map(\.id)
            },
            resolve: { side, id in
                let creating = side == .left
                let items = creating ? store.catalog.createCollectionRecommendations
                    : store.catalog.addToSelectedCollectionRecommendations
                guard let item = items.first(where: { $0.id == id }) else { return nil }
                let target = creating ? nil : selectedCollection
                guard creating || (target != nil && target?.databaseID == item.recommendation.targetCollectionID) else {
                    return nil
                }
                return SeriesRecommendationPreview(
                    item: item, collection: target, existing: creating ? [] : selectedCollectionMemberBooks,
                    fallbackName: localizer.string(.untitledCollection)
                )
            },
            decide: { preview, accept, finish in
                store.catalog.reviewSeries(preview, accept: accept,
                    useSemanticSimilarity: isSemanticSeriesRecommendationEnabled, completion: finish)
            }
        )
    }

    private func chooseSuggestion(_ side: ManagementSide, _ id: String) {
        review.choose(side, id, in: reviewSource)
        browser.overlay = nil
    }

    private func cancelReview() {
        review.close()
        listPanel.showingSuggestions = false
    }

    private func openCollection(_ target: String) {
        cancelReview()
        if !filteredCollections.contains(where: { $0.id == target }) { listPanel.regular.query = "" }
        listPanel.regular.anchor = target
        store.catalog.selectedCollectionID = target
    }

    private func suggestionName(_ item: CollectionRecommendationDisplayItem) -> String {
        SeriesRecommendationPreview.inferredName(item.books, fallbackName: localizer.string(.untitledCollection))
    }

    private func suggestionReasons(_ item: CollectionRecommendationDisplayItem) -> String {
        item.recommendation.reasons.map { localizer.collectionRecommendationReason($0) }.joined(separator: " · ")
    }

    private var reviewPanel: some View {
        ManagementReviewPanel(
            browser: browser, state: review, source: reviewSource, localizer: localizer, title: { $0.name },
            reasons: { suggestionReasons($0.item) }, onCancel: cancelReview, onOpen: openCollection
        ) { preview in
            SeriesReviewMembers(preview: preview, titleDisplayMode: titleDisplayMode, localizer: localizer,
                                onSelect: onSelect)
        }
    }

    private var filteredAddSuggestions: [CollectionRecommendationDisplayItem] {
        guard let groupID = selectedCollection?.databaseID else { return [] }
        let query = candidatePanel.suggestions.query
        let token = managementSearchToken(query)
        return store.catalog.addToSelectedCollectionRecommendations.filter { item in
            guard item.recommendation.targetCollectionID == groupID else { return false }
            return token.isEmpty || item.books.contains {
                managementMatchesTitle($0, mode: titleDisplayMode, token: token)
                    || store.catalog.matchesManagementCreator($0, query: query)
            }
        }
    }

    private var candidateColumn: some View {
        let items = filteredAddSuggestions
        return ManagementCandidatePanel(
            browser: browser, state: candidatePanel, catalog: store.catalog, groupID: selectedCollection?.databaseID,
            titleDisplayMode: titleDisplayMode, isTagTranslationEnabled: isTagTranslationEnabled,
            pageSize: $candidatePageSize, localizer: localizer,
            suggestionIDs: items.map(\.id), totalSuggestions: store.catalog.addToSelectedCollectionRecommendations.count,
            onSuggestion: { chooseSuggestion(.right, $0) },
            onSelect: onSelect,
            onAdd: { book in
                if let collection = selectedCollection { requestSeriesMove([book], to: collection) }
            }
        ) {
            ManagementExpandableScrollList(
                items: items, context: .init(groupID: selectedCollection?.databaseID), usesGlassPreview: true,
                anchor: Bindable(candidatePanel.suggestions).anchor
            ) { item, expansion, controller in
                if let book = item.books.first {
                    ManagementSuggestionRow(
                        id: item.id, book: book, title: BookTitleFormatter.displayTitle(for: book, mode: titleDisplayMode),
                        subtitle: suggestionReasons(item), selected: review.side == .right && review.selectedID == item.id,
                        cursor: candidatePanel.suggestions.cursor == item.id, localizer: localizer,
                        expansion: expansion, toggleExpansion: { controller.togglePinned(for: item.id) }
                    ) { chooseSuggestion(.right, item.id) }
                }
            } preview: { item in
                if let book = item.books.first {
                    ManagementBookExpandedInfo(book: book, localizer: localizer, showsDivider: false, scrollsTags: false)
                }
            }
        }
    }

    @ViewBuilder
    private var memberColumn: some View {
        if let collection = selectedCollection {
            let members = selectedCollectionMemberBooks
            let selected = memberSelection.selectedIDs
            let movement = CollectionMemberMovement(orderedIDs: members.map(\.id), selectedIDs: selected)
            VStack(alignment: .leading, spacing: 10) {
                header(for: collection, memberCount: members.count)
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(Array(members.enumerated()), id: \.element.id) { index, book in
                            CollectionMemberCard(
                                store: store,
                                book: book,
                                number: index + 1,
                                isSelected: selected.contains(book.id),
                                canMoveUp: selected.contains(book.id) ? movement.up : index > 0,
                                canMoveDown: selected.contains(book.id) ? movement.down : index + 1 < members.count,
                                canMoveToAnother: store.catalog.collections.count > 1,
                                isDragging: memberDrag != nil,
                                target: memberDropTarget?.bookID == book.id ? memberDropTarget : nil,
                                titleDisplayMode: titleDisplayMode,
                                localizer: localizer,
                                onSelect: onSelect,
                                onOpenVersions: onOpenVersions,
                                onSelectRow: { selectMember(book) },
                                onSecondaryClick: { toggleMemberForSecondaryClick(book) },
                                contextCount: contextMemberIDs(for: book).count,
                                onMove: { direction in moveContextMembers(for: book, direction: direction) },
                                onMoveToBoundary: { atStart in moveContextMembersToBoundary(for: book, atStart: atStart) },
                                onMoveToCollection: { presentMoveDestination(for: book) },
                                onRemove: { removeContextMembers(for: book) },
                                onRemoveOne: { removeSingleMember(book, from: collection) },
                                onDrag: { location in
                                    trackDrag(at: location, from: book, in: collection)
                                },
                                onDrop: { location in
                                    defer { finishMemberDrag() }
                                    guard memberDrag != nil else { return }
                                    trackDrag(at: location, from: book, in: collection)
                                    if let target = memberDropTarget, target.valid,
                                       let memberDrag, memberDrag.collectionID == collection.id {
                                        commitMemberOrder(memberDrag.order(insertingAt: target), in: collection)
                                    }
                                },
                                onCancelDrag: finishMemberDrag
                            )
                            .onGeometryChange(for: CGRect.self) { proxy in
                                proxy.frame(in: .named("series-members"))
                            } action: { frame in
                                dragLayout.frames[book.id] = frame
                            }
                            .onDisappear { dragLayout.frames.removeValue(forKey: book.id) }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                }
                .coordinateSpace(name: "series-members")
                .onGeometryChange(for: CGSize.self) { $0.size } action: { dragLayout.size = $0 }
                .scrollPosition(id: $memberAnchor)
                .task(id: autoScroll) {
                    guard autoScroll != 0 else { return }
                    while let memberDrag, !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(230)) } catch { return }
                        guard let edgeID = dragLayout.edgeID(direction: autoScroll),
                              let index = memberDrag.order.firstIndex(of: edgeID),
                              memberDrag.order.indices.contains(index + autoScroll) else { continue }
                        memberAnchor = memberDrag.order[index + autoScroll]
                    }
                }
                .safeAreaInset(edge: .bottom, alignment: .leading, spacing: 8) {
                    CollectionManagementStatus(
                        localizer: localizer, count: members.count, movement: movement,
                        canMoveToAnother: store.catalog.collections.count > 1,
                        onOrder: { order in commitMemberOrder(order, in: collection) },
                        onMove: {
                            movingMemberIDs = selected
                            isMoveDestinationPresented = true
                        },
                        onRemove: {
                            let books = members.filter { selected.contains($0.id) }
                            memberSelection.clear()
                            store.catalog.removeBooks(books, from: collection)
                        },
                        onClear: { memberSelection.clear() }
                    )
                    .padding(.horizontal, 6)
                    .padding(.bottom, 2)
                }
                .onExitCommand {
                    guard !browser.dismissOverlay() else { return }
                    finishMemberDrag()
                    memberSelection.clear()
                }
            }
        } else {
            ManagementUnavailableView(
                title: localizer.string(.selectCollection),
                systemImage: "rectangle.stack",
                description: localizer.string(.collectionManagementDescription)
            )
        }
    }

    private func header(for collection: BookCollection, memberCount: Int) -> some View {
        HStack(spacing: 10) {
            collectionNameHeader(collection)
                .accessibilityIdentifier("series-name")
            Button { store.catalog.autoSortBooks(in: collection) } label: {
                ViewThatFits(in: .horizontal) {
                    Label(localizer.string(.autoSortCollection), systemImage: "arrow.up.arrow.down").fixedSize()
                    Image(systemName: "arrow.up.arrow.down")
                }
            }
            .disabled(memberCount < 2)
            .help(localizer.string(.autoSortCollection))
            .accessibilityLabel(localizer.string(.autoSortCollection))
            .accessibilityIdentifier("series-sort")
            Menu {
                Button(localizer.string(.filesRename), systemImage: "pencil") { beginNameEdit(collection) }
                Button(localizer.string(.searchSeriesDetails), systemImage: "rectangle.stack") { onOpenSeries(collection) }
                Divider()
                Button(role: .destructive) {
                    collectionToDelete = collection
                    isDeleteConfirmationPresented = true
                } label: {
                    Label(localizer.string(.deleteCollection), systemImage: "trash")
                }
                .disabled(collection.databaseID.map { store.catalog.savingOrganizationKeys.contains("collection:\($0)") } ?? true)
            } label: {
                Image(systemName: "ellipsis").frame(width: 22)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityIdentifier("series-more")
            .help(localizer.string(.managementMoreActions))
            .accessibilityLabel(localizer.string(.managementMoreActions))
        }
        .padding(.horizontal, 6)
        .frame(minHeight: 34)
    }

    private func beginNameEdit(_ collection: BookCollection) {
        collectionName = collection.name
        editingCollection = collection
    }

    private var filteredCreateSuggestions: [CollectionRecommendationDisplayItem] {
        let token = managementSearchToken(listPanel.suggestions.query)
        return store.catalog.createCollectionRecommendations.filter { item in
            token.isEmpty || managementSearchToken(suggestionName(item)).contains(token)
                || item.books.contains { managementMatchesTitle($0, mode: titleDisplayMode, token: token) }
        }
    }

    private var collectionListColumn: some View {
        let items = filteredCreateSuggestions
        return ManagementGroupPanel(
            browser: browser, state: listPanel, series: true, localizer: localizer,
            ids: filteredCollections.map(\.id), total: store.catalog.collections.count,
            suggestionIDs: items.map(\.id), totalSuggestions: store.catalog.createCollectionRecommendations.count,
            selectedID: store.catalog.selectedCollectionID,
            onSelect: { store.catalog.selectedCollectionID = $0 },
            onSuggestion: { chooseSuggestion(.left, $0) }
        ) { id in
            if let collection = store.catalog.collection(id: id) {
                ManagementGroupListRow(
                    title: collection.name,
                    memberCountText: localizer.collectionBookCount(store.catalog.displayBooks(in: collection).count),
                    recommendationCount: recommendationCount(collection), isSelected: store.catalog.selectedCollectionID == id,
                    isSaving: store.catalog.savingOrganizationKeys.contains("collection:\(id)"), localizer: localizer
                )
            }
        } suggestions: {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items) { item in
                        if let book = item.books.first {
                            ManagementSuggestionRow(
                                id: item.id, book: book, title: suggestionName(item),
                                subtitle: localizer.collectionBookCount(item.books.count),
                                selected: review.side == .left && review.selectedID == item.id,
                                cursor: listPanel.suggestions.cursor == item.id, localizer: localizer
                            ) { chooseSuggestion(.left, item.id) }
                        }
                    }
                }.scrollTargetLayout()
            }
            .scrollPosition(id: Bindable(listPanel.suggestions).anchor)
        }
    }

    private func confirmCollectionDeletion() {
        guard let requested = collectionToDelete,
              let collection = store.catalog.collection(id: requested.id),
              let id = collection.databaseID,
              !store.catalog.savingOrganizationKeys.contains("collection:\(id)") else {
            collectionToDelete = nil
            return
        }
        deletionFollowUp = CollectionDeletionFollowUp(
            deletedID: collection.id,
            orderedIDs: filteredCollections.map(\.id)
        )
        deletionSelectionChangedByUser = false
        collectionToDelete = nil
        store.catalog.deleteCollection(collection)
    }

    private func reconcileCollectionDeletion(availableIDs: [BookCollection.ID]) {
        guard let deletionFollowUp, !availableIDs.contains(deletionFollowUp.deletedID) else { return }
        defer {
            self.deletionFollowUp = nil
            deletionSelectionChangedByUser = false
        }
        guard !deletionSelectionChangedByUser else { return }
        store.catalog.selectedCollectionID = deletionFollowUp.neighbor(
            availableIDs: filteredCollections.map(\.id)
        )
    }

    private func selectMember(_ book: LibraryBook) {
        let modifiers = NSApp.currentEvent?.modifierFlags ?? []
        memberSelection.select(
            book.id,
            orderedIDs: selectedCollectionMemberBooks.map(\.id),
            command: modifiers.contains(.command),
            shift: modifiers.contains(.shift)
        )
    }

    private func toggleMemberForSecondaryClick(_ book: LibraryBook) {
        memberSelection.toggleForSecondaryClick(book.id, orderedIDs: selectedCollectionMemberBooks.map(\.id))
    }

    private func contextMemberIDs(for book: LibraryBook) -> Set<LibraryBook.ID> {
        memberSelection.menuTargetIDs(for: book.id)
    }

    private func contextMemberBooks(for book: LibraryBook) -> [LibraryBook] {
        let ids = contextMemberIDs(for: book)
        return selectedCollectionMemberBooks.filter { ids.contains($0.id) }
    }

    private func commitMemberOrder(_ orderedIDs: [LibraryBook.ID], in collection: BookCollection) {
        let current = selectedCollectionMemberBooks
        guard orderedIDs != current.map(\.id) else { return }
        let booksByID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
        let orderedBooks = orderedIDs.compactMap { booksByID[$0] }
        guard orderedBooks.count == current.count else { return }
        store.catalog.reorderBooks(orderedBooks, in: collection)
    }

    private func moveContextMembers(for book: LibraryBook, direction: CollectionMoveDirection) {
        guard let collection = selectedCollection else { return }
        let orderedIDs = selectedCollectionMemberBooks.map(\.id)
        commitMemberOrder(CollectionMemberOrderPlanner.shifted(
            orderedIDs,
            selectedIDs: contextMemberIDs(for: book),
            direction: direction
        ), in: collection)
    }

    private func moveContextMembersToBoundary(for book: LibraryBook, atStart: Bool) {
        guard let collection = selectedCollection else { return }
        let orderedIDs = selectedCollectionMemberBooks.map(\.id)
        commitMemberOrder(CollectionMemberOrderPlanner.movedToBoundary(
            orderedIDs,
            selectedIDs: contextMemberIDs(for: book),
            atStart: atStart
        ), in: collection)
    }

    private func removeSingleMember(_ book: LibraryBook, from collection: BookCollection) {
        memberSelection.clear()
        store.catalog.removeBook(book, from: collection)
    }

    private func removeContextMembers(for book: LibraryBook) {
        guard let collection = selectedCollection else { return }
        let books = contextMemberBooks(for: book)
        memberSelection.clear()
        store.catalog.removeBooks(books, from: collection)
    }

    private func presentMoveDestination(for book: LibraryBook) {
        movingMemberIDs = contextMemberIDs(for: book)
        isMoveDestinationPresented = true
    }

    private func moveSelectedMembers(to destination: BookCollection) {
        let books = selectedCollectionMemberBooks.filter { movingMemberIDs.contains($0.id) }
        isMoveDestinationPresented = false
        movingMemberIDs.removeAll()
        memberSelection.clear()
        guard !books.isEmpty else { return }
        requestSeriesMove(books, to: destination)
    }

    private func requestSeriesMove(_ books: [LibraryBook], to collection: BookCollection) {
        if books.contains(where: { store.catalog.seriesIDs(for: $0).count > 1 }) {
            seriesConflictConfirmation = SeriesConflictConfirmation(collectionName: collection.name) {
                store.catalog.addBooks(books, to: collection)
            }
        } else {
            store.catalog.addBooks(books, to: collection)
        }
    }

    private func trackDrag(at point: CGPoint, from book: LibraryBook, in collection: BookCollection) {
        if memberDrag == nil {
            let order = selectedCollectionMemberBooks.map(\.id)
            if !memberSelection.selectedIDs.contains(book.id) {
                memberSelection.select(book.id, orderedIDs: order)
            }
            memberDrag = CollectionMemberDrag(collectionID: collection.id, order: order, bookIDs: memberSelection.selectedIDs)
        }
        guard let memberDrag, memberDrag.collectionID == collection.id else { return }
        autoScroll = dragLayout.direction(at: point)
        let target = dragLayout.target(at: point, for: memberDrag)
        if memberDropTarget != target { memberDropTarget = target }
    }

    private func finishMemberDrag() {
        memberDrag = nil
        memberDropTarget = nil
        autoScroll = 0
    }

    private func collectionMatchesSearch(_ collection: BookCollection, query: String) -> Bool {
        managementSearchToken(collection.name).contains(query) || store.catalog.displayBooks(in: collection).contains {
            managementMatchesTitle($0, mode: titleDisplayMode, token: query)
        }
    }

    @ViewBuilder
    private func collectionNameHeader(_ collection: BookCollection) -> some View {
        if editingCollection?.id == collection.id {
            TextField(localizer.string(.collectionName), text: $collectionName)
                .managementGlassSearchField()
                .font(.title2.weight(.semibold))
                .focused($isCollectionNameFocused)
                .onSubmit(finishCollectionNameEdit)
                .onExitCommand(perform: cancelCollectionNameEdit)
                .onChange(of: isCollectionNameFocused) { _, isFocused in
                    if !isFocused { finishCollectionNameEdit() }
                }
                .task { isCollectionNameFocused = true }
        } else {
            Button { beginNameEdit(collection) } label: {
                Text(collection.name)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .help(collection.name + "\n" + localizer.string(.filesRename))
            .frame(minHeight: 32)
        }
    }

    private func finishCollectionNameEdit() {
        guard let editingCollection else { return }
        let proposedName = collectionName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.editingCollection = nil
        isCollectionNameFocused = false
        if !proposedName.isEmpty && proposedName != editingCollection.name {
            store.catalog.renameCollection(editingCollection, name: proposedName)
        }
    }

    private func cancelCollectionNameEdit() {
        guard let editingCollection else { return }
        collectionName = editingCollection.name
        self.editingCollection = nil
        isCollectionNameFocused = false
    }
}

/// Row geometry is only read during a handle drag. Scrolling a long series
/// should not invalidate the workspace for every row that moves.
@MainActor private final class SeriesDragLayout {
    var frames: [String: CGRect] = [:]
    var size: CGSize = .zero

    func direction(at point: CGPoint) -> Int {
        guard CGRect(origin: .zero, size: size).contains(point) else { return 0 }
        return point.y < 24 ? -1 : point.y > size.height - 24 ? 1 : 0
    }

    func edgeID(direction: Int) -> String? {
        let visible = frames.filter { $0.value.intersects(CGRect(origin: .zero, size: size)) }
        return visible.min { direction < 0 ? $0.value.minY < $1.value.minY : $0.value.maxY > $1.value.maxY }?.key
    }

    func target(at point: CGPoint, for drag: CollectionMemberDrag) -> CollectionMemberDropTarget? {
        guard CGRect(origin: .zero, size: size).contains(point),
              let (id, frame) = frames.first(where: { $0.value.insetBy(dx: 0, dy: -4).contains(point) }) else { return nil }
        let edge: CollectionMemberDropEdge = point.y < frame.midY ? .top : .bottom
        let target = CollectionMemberDropTarget(bookID: id, edge: edge, valid: true)
        return CollectionMemberDropTarget(bookID: id, edge: edge, valid: drag.order(insertingAt: target) != drag.order)
    }
}

private struct CollectionMemberDrag {
    let collectionID: BookCollection.ID
    let order: [LibraryBook.ID]
    let bookIDs: Set<LibraryBook.ID>

    func order(insertingAt target: CollectionMemberDropTarget) -> [LibraryBook.ID] {
        guard let index = order.firstIndex(of: target.bookID) else { return order }
        return CollectionMemberOrderPlanner.inserted(order, selectedIDs: bookIDs,
                                                     beforeIndex: index + (target.edge == .bottom ? 1 : 0))
    }
}

private enum CollectionMemberDropEdge: Equatable {
    case top
    case bottom
}

private struct CollectionMemberDropTarget: Equatable {
    let bookID: LibraryBook.ID
    let edge: CollectionMemberDropEdge
    let valid: Bool
}

private struct CollectionMemberCard: View {
    @Environment(\.nyaehAccentColor) private var accentColor
    @Bindable var store: OrganizationStore
    let book: LibraryBook
    let number: Int
    let isSelected: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let canMoveToAnother: Bool
    let isDragging: Bool
    let target: CollectionMemberDropTarget?
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onSelect: (LibraryBook) -> Void
    let onOpenVersions: (String) -> Void
    let onSelectRow: () -> Void
    let onSecondaryClick: () -> Void
    let contextCount: Int
    let onMove: (CollectionMoveDirection) -> Void
    let onMoveToBoundary: (Bool) -> Void
    let onMoveToCollection: () -> Void
    let onRemove: () -> Void
    let onRemoveOne: () -> Void
    let onDrag: (CGPoint) -> Void
    let onDrop: (CGPoint) -> Void
    let onCancelDrag: () -> Void

    @GestureState private var draggingHandle = false
    @State private var isHovered = false
    @State private var isFinderUnavailable = false
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.browsingFocusEffectHidden) private var browsingFocusEffectHidden

    private var showsControls: Bool { isHovered || isFocused || isDragging }

    private var details: [String] {
        var values: [String] = []
        let language = book.languageCode.trimmingCharacters(in: .whitespacesAndNewlines)
        if !language.isEmpty && language.lowercased() != "unknown" {
            values.append(BookCardLanguageLabel(language, interfaceLanguage: localizer.language).fullName)
        }
        if let pages = [book.fileCount, book.pages].compactMap({ $0 }).first(where: { $0 > 0 }) {
            values.append(localizer.bookPageCount(pages))
        }
        return values
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(String(format: "%02d", number))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
                .accessibilityLabel("\(number)")

            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 30)
                    .contentShape(Rectangle())
                    .opacity(showsControls ? 1 : 0)
                    .allowsHitTesting(showsControls)
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("series-members"))
                        .updating($draggingHandle) { _, active, _ in active = true }
                        .onChanged { onDrag($0.location) }
                        .onEnded { onDrop($0.location) })
                    .onChange(of: draggingHandle) { _, dragging in
                        if !dragging { onCancelDrag() }
                    }
                    .accessibilityIdentifier("series-drag-\(book.id)")
                    .accessibilityLabel(localizer.string(.managementDragToSort))
                    .help(localizer.string(.managementDragToSort))

                ManagementCoverButton(book: book, width: 72, height: 100, cornerRadius: 7, onSelect: onSelect)
                    .accessibilityIdentifier("series-cover-\(book.id)")
                    .overlay(alignment: .topTrailing) {
                        if isSelected { ManagementMemberSelectionMark().padding(4) }
                    }

                VStack(alignment: .leading, spacing: 6) {
                    BookTitleCopyButton(
                        book: book,
                        titleDisplayMode: titleDisplayMode,
                        localizer: localizer,
                        showsFullTitleHelp: true
                    )
                    FlowLayout(spacing: 6) {
                        if !details.isEmpty {
                            Text(details.joined(separator: " · "))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if let groupID = book.versionGroupID,
                           let group = store.catalog.versionGroup(id: String(groupID)),
                           store.catalog.books(inVersionGroup: group).count > 1 {
                            Button {
                                onOpenVersions(group.id)
                            } label: {
                                Label(localizer.versionBookCount(store.catalog.books(inVersionGroup: group).count),
                                      systemImage: "square.2.layers.3d")
                            }
                            .buttonStyle(.link)
                            .help(localizer.string(.cardManageVersions))
                            .accessibilityIdentifier("series-versions-\(book.id)")
                        }
                    }
                    .font(.caption)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if let id = book.databaseID,
                   store.catalog.savingOrganizationKeys.contains("book:\(id)") {
                    ProgressView().controlSize(.mini)
                }

                HStack(spacing: 6) {
                    Menu {
                        Button(localizer.string(.details)) { onSelect(book) }
                        Button(localizer.string(.managementShowInFinder)) { revealInFinder() }
                        Divider()
                        Button(localizer.string(.moveUp)) { onMove(.up) }.disabled(!canMoveUp)
                        Button(localizer.string(.moveDown)) { onMove(.down) }.disabled(!canMoveDown)
                        Button(localizer.string(.managementMoveToTop)) { onMoveToBoundary(true) }.disabled(!canMoveUp)
                        Button(localizer.string(.managementMoveToBottom)) { onMoveToBoundary(false) }.disabled(!canMoveDown)
                        Button(localizer.string(.managementMoveToCollection), action: onMoveToCollection)
                            .disabled(!canMoveToAnother)
                        Divider()
                        Button(role: .destructive, action: onRemove) {
                            Text("\(localizer.string(.managementRemoveFromCollection)) · \(localizer.selectedBookCount(contextCount))")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .accessibilityLabel(localizer.string(.managementMoreActions))
                    .help(localizer.string(.managementMoreActions))

                    Button(role: .destructive, action: onRemoveOne) {
                        Image(systemName: "minus.circle")
                            .foregroundStyle(.red)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(localizer.string(.remove))
                    .help(localizer.string(.remove))
                }
                .opacity(showsControls ? 1 : 0)
                .allowsHitTesting(showsControls)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: showsControls)
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .frame(minHeight: 120)
            .frame(maxWidth: .infinity, alignment: .leading)
            .managementListRow(isSelected: isSelected, accentColor: accentColor)
            .overlay {
                if let target, !target.valid {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [4]))
                        .overlay(alignment: .trailing) {
                            Image(systemName: "nosign").foregroundStyle(.red).padding(.trailing, 6)
                        }
                        .allowsHitTesting(false)
                } else if let dropEdge = target?.edge {
                    VStack(spacing: 0) {
                        if dropEdge == .bottom { Spacer(minLength: 0) }
                        Capsule()
                            .fill(accentColor)
                            .frame(height: 3)
                            .padding(.horizontal, 6)
                        if dropEdge == .top { Spacer(minLength: 0) }
                    }
                    .allowsHitTesting(false)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityIdentifier("series-member-\(book.id)")
            .onTapGesture(perform: onSelectRow)
            .onHover { isHovered = $0 }
            .focusable()
            .focused($isFocused)
            .focusEffectDisabled(browsingFocusEffectHidden)
            .overlay {
                SearchSecondaryClickBridge(onSecondaryClick: onSecondaryClick)
            }
            .accessibilityAction(named: Text(localizer.string(.moveUp))) { onMove(.up) }
            .accessibilityAction(named: Text(localizer.string(.moveDown))) { onMove(.down) }
            .accessibilityAction(named: Text(localizer.string(.managementMoveToTop))) { onMoveToBoundary(true) }
            .accessibilityAction(named: Text(localizer.string(.managementMoveToBottom))) { onMoveToBoundary(false) }
            .accessibilityAction(named: Text(localizer.string(.managementMoveToCollection)), onMoveToCollection)
            .accessibilityAction(named: Text(localizer.string(.remove)), onRemove)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .alert(localizer.string(.managementFinderUnavailable), isPresented: $isFinderUnavailable) {
                Button(localizer.string(.managementAcknowledge), role: .cancel) {}
            }
        }
    }

    private func revealInFinder() {
        guard let url = CollectionMemberFinderReveal.fileURL(
            for: book.filepath,
            fileExists: { _ in book.exist }
        ) else {
            isFinderUnavailable = true
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}

private struct CollectionMoveDestinationSheet: View {
    let collections: [BookCollection]
    let localizer: AppLocalizer
    let onChoose: (BookCollection) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var matches: [BookCollection] {
        let query = managementSearchToken(search)
        return collections.filter { query.isEmpty || managementSearchToken($0.name).contains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(localizer.string(.managementMoveToCollection))
                .font(.headline)
            TextField(localizer.string(.searchCollections), text: $search)
                .textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(matches) { collection in
                        Button(collection.name) {
                            onChoose(collection)
                            dismiss()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("series-destination-\(collection.id)")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                    }
                }
            }
            HStack {
                Spacer()
                Button(localizer.string(.cancel)) { dismiss() }
            }
        }
        .padding(18)
        .frame(width: 420, height: 500)
    }
}

private struct SeriesReviewMembers: View {
    @Environment(\.nyaehAccentColor) private var accentColor
    let preview: SeriesRecommendationPreview
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onSelect: (LibraryBook) -> Void

    var body: some View {
        let positions = Dictionary(uniqueKeysWithValues: preview.existing.enumerated().map { ($0.element.id, $0.offset + 1) })
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(Array(preview.books.enumerated()), id: \.element.id) { index, book in
                    member(book, position: index + 1, previous: positions[book.id])
                }
            }
        }
    }

    private func member(_ book: LibraryBook, position: Int, previous: Int?) -> some View {
        let title = BookTitleFormatter.displayTitle(for: book, mode: titleDisplayMode)
        let added = preview.collection != nil && previous == nil
        return Button {
            onSelect(book)
        } label: {
            HStack(spacing: 10) {
                Text(String(format: "%02d", position))
                    .font(.body.monospacedDigit().weight(.semibold))
                    .frame(minWidth: 30)
                BookCoverThumbnail(book: book, width: 46, height: 64, cornerRadius: 5)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).lineLimit(2).help(title)
                    HStack(spacing: 8) {
                        if added {
                            Label(localizer.string(.managementReviewProposed), systemImage: "plus.circle.fill")
                                .foregroundStyle(.tint)
                        } else if let previous, previous != position {
                            Text("\(previous) → \(position)").monospacedDigit().foregroundStyle(.secondary)
                        }
                        if preview.item.recommendation.reasons.contains("implicitFirstVolume"),
                           SeriesTitleAnalysis(title: book.titleJpn ?? book.title)?.isCleanUnnumbered == true {
                            Text(localizer.implicitFirstVolumeOrdinalLabel()).foregroundStyle(.secondary)
                        }
                    }
                    .font(.caption.weight(.medium))
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 10))
            .overlay { if added { RoundedRectangle(cornerRadius: 10).fill(accentColor.opacity(0.08)) } }
            .overlay {
                if added { RoundedRectangle(cornerRadius: 10).strokeBorder(accentColor, lineWidth: 1.5) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("management-review-member-\(book.id)")
    }
}

struct SeriesConflictConfirmation {
    let collectionName: String
    let commit: @MainActor () -> Void
}

extension View {
    func confirmSeriesConflict(_ pending: Binding<SeriesConflictConfirmation?>, localizer: AppLocalizer) -> some View {
        alert(localizer.string(.addToCollection), isPresented: Binding(
            get: { pending.wrappedValue != nil },
            set: { if !$0 { pending.wrappedValue = nil } }
        ), presenting: pending.wrappedValue) { confirmation in
            Button(localizer.string(.addToCollection), action: confirmation.commit)
            Button(localizer.string(.cancel), role: .cancel) {}
        } message: { confirmation in
            Text(String(format: localizer.string(.confirmVersionSeriesAssignment), confirmation.collectionName))
        }
    }
}
