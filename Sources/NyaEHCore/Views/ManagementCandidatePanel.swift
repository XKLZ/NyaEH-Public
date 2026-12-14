import SwiftUI

private struct CandidatePage: Equatable {
    let books: [LibraryBook]
    let translated: Bool
    let revision: Int
}

private struct CandidateRequest: Equatable {
    let group: Int64
    let revision: Int
    let tags: Int
    let query: String
    let translated: Bool
}

/// Keep the previous page alive during a search. A pending request may show
/// the old cards, but only a result matching the current request may be added.
struct ManagementCandidatePanel<Suggestions: View>: View {
    let browser: ManagementBrowserState
    let state: ManagementPanelState
    let catalog: CatalogStore
    let groupID: Int64?
    let titleDisplayMode: BookTitleDisplayMode
    let isTagTranslationEnabled: Bool
    @Binding var pageSize: Int
    let localizer: AppLocalizer
    let suggestionIDs: [String]
    let totalSuggestions: Int
    let onSuggestion: (String) -> Void
    let onSelect: (LibraryBook) -> Void
    let onAdd: (LibraryBook) -> Void
    @ViewBuilder let suggestions: () -> Suggestions

    @State private var pageTags: [String: [TagDisplaySummary]] = [:]
    @State private var candidates: [LibraryBook] = []
    @State private var loaded: CandidateRequest?

    private var request: CandidateRequest? {
        guard browser.rightVisible, !state.showingSuggestions, let groupID else { return nil }
        return CandidateRequest(group: groupID, revision: catalog.derivedDataRevision,
                                tags: catalog.tagSummaryRevision, query: state.regular.query,
                                translated: isTagTranslationEnabled)
    }

    private var page: [LibraryBook] {
        guard loaded?.group == groupID else { return [] }
        return Pagination.pageItems(candidates, page: state.page, pageSize: pageSize)
    }

    var body: some View {
        let query = request
        let books = page
        ManagementColumn {
            ManagementPanelHeader(
                browser: browser, side: .right, state: state, localizer: localizer,
                title: .candidateArea, tabs: (.candidates, .managementAddRecommendationsTab),
                counts: (loaded?.group == groupID ? candidates.count : 0, totalSuggestions),
                prompt: .searchCandidates,
                ids: state.showingSuggestions ? suggestionIDs : books.map(\.id),
                onSubmit: { id in
                    if state.showingSuggestions { onSuggestion(id) }
                    else if let book = books.first(where: { $0.id == id }), loaded == request { onSelect(book) }
                }
            )
            if groupID == nil {
                ManagementUnavailableView(
                    title: localizer.string(browser.series ? .selectCollection : .selectVersionGroup),
                    systemImage: browser.series ? "rectangle.stack" : "square.2.layers.3d",
                    description: localizer.string(browser.series ? .collectionManagementDescription : .versionManagementDescription)
                )
            } else if state.showingSuggestions {
                if suggestionIDs.isEmpty {
                    ManagementUnavailableView(
                        title: localizer.string(totalSuggestions == 0 ? .managementNoRecommendations : .managementNoResults),
                        systemImage: "sparkles", description: ""
                    )
                } else {
                    suggestions()
                }
            } else if books.isEmpty {
                if loaded != query {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ManagementUnavailableView(
                        title: localizer.string(state.regular.query.isEmpty ? .managementNoCandidates : .managementNoResults),
                        systemImage: "books.vertical", description: ""
                    )
                }
            } else {
                candidateList(books)
                pagination
            }
        }
        .task(id: catalog.tagSummaryRevision) { await catalog.prepareManagementCreators() }
        .task(id: query) {
            guard let query, loaded != query else { return }
            if loaded?.group == query.group, loaded?.query != query.query {
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            }
            let result = browser.series
                ? await catalog.collectionCandidateBooksAsync(query: query.query)
                : await catalog.versionCandidateBooksAsync(query: query.query)
            guard !Task.isCancelled, query == request else { return }
            if let loaded, loaded.group != query.group || loaded.query != query.query {
                state.page = 1
                state.regular.anchor = nil
            }
            state.page = Pagination.clampedPage(state.page, itemCount: result.count, pageSize: pageSize)
            if candidates != result { candidates = result }
            loaded = query
        }
        .onChange(of: pageSize) { _, _ in
            state.page = 1
            state.regular.cursor = nil
            state.regular.anchor = nil
        }
        .onChange(of: state.page) { _, _ in
            state.regular.cursor = nil
            state.regular.anchor = nil
        }
    }

    private func candidateList(_ books: [LibraryBook]) -> some View {
        let rows = books.map { book in
            ManagementCandidateRowItem(
                book: book, displayTitle: BookTitleFormatter.displayTitle(for: book, mode: titleDisplayMode),
                previewTags: Array((pageTags[book.id] ?? []).prefix(4))
            )
        }
        return ManagementExpandableScrollList(
            items: rows, context: .init(groupID: groupID, pageSize: pageSize),
            usesGlassPreview: true, anchor: Bindable(state.regular).anchor
        ) { item, expansion, controller in
            CandidateBookRow(
                item: item, expansion: expansion, onToggleExpansion: { controller.togglePinned(for: item.id) },
                localizer: localizer, actionTitle: localizer.string(browser.series ? .addToCollection : .addToVersionGroup),
                systemImage: "plus.circle.fill",
                action: {
                    let selection = browser.series ? catalog.selectedCollectionID : catalog.selectedVersionGroupID
                    guard loaded == request, let groupID, selection == String(groupID),
                          let current = catalog.book(id: item.id), current == item.book else { return }
                    onAdd(current)
                },
                canAdd: loaded == request && !catalog.savingOrganizationKeys.contains("book:\(item.id)"),
                onSelect: onSelect
            )
            .overlay { ManagementCursorMark(active: state.regular.cursor == item.id) }
        } preview: { item in
            ManagementBookExpandedInfo(book: item.book, localizer: localizer, showsDivider: false, scrollsTags: false)
        }
        .task(id: CandidatePage(books: books, translated: isTagTranslationEnabled, revision: catalog.tagSummaryRevision)) {
            let tags = await catalog.candidatePageTags(books, translated: isTagTranslationEnabled)
            if !Task.isCancelled { pageTags = tags }
        }
    }

    private var pagination: some View {
        let page = Bindable(state).page
        return HStack {
            PageSizePicker(page: page, pageSize: $pageSize, localizer: localizer,
                           allowedPageSizes: AppPreferences.managementCandidatePageSizeValues)
                .labelsHidden().fixedSize()
            PageNavigationControls(page: page, pageSize: pageSize, itemCount: candidates.count,
                                   localizer: localizer, usesIconOnlyNavigation: true)
                .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .disabled(loaded != request)
    }
}
