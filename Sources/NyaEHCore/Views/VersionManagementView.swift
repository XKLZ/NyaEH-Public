import AppKit
import SwiftUI

struct VersionManagementView: View {
    @Binding var requestedGroupID: String?
    var detailMemberID: LibraryBook.ID? = nil
    @Environment(\.undoManager) private var undoManager
    @Bindable var store: OrganizationStore
    let titleDisplayMode: BookTitleDisplayMode
    let isTagTranslationEnabled: Bool
    @Binding var candidatePageSize: Int
    let localizer: AppLocalizer
    let onSelect: (LibraryBook) -> Void
    let onOpenReader: (LibraryBook) -> Void

    let browser: ManagementBrowserState
    @State private var listPanel = ManagementPanelState()
    @State private var candidatePanel = ManagementPanelState()
    @State private var review = ManagementReviewState<VersionRecommendationPreview>()
    @State private var memberAnchor: LibraryBook.ID?
    @State private var selectedMemberID: LibraryBook.ID?
    @State private var memberToRemove: LibraryBook?
    @State private var groupToDelete: BookVersionGroup?

    private var selectedGroup: BookVersionGroup? {
        store.catalog.selectedVersionGroupID.flatMap(store.catalog.versionGroup(id:))
    }

    private var filteredVersionGroups: [BookVersionGroup] {
        _ = store.catalog.derivedDataRevision
        let query = managementSearchToken(listPanel.regular.query)
        let matches = store.catalog.versionGroups.filter { group in
            query.isEmpty || managementSearchToken(groupTitle(group)).contains(query)
                || store.catalog.books(inVersionGroup: group).contains {
                    managementMatchesTitle($0, mode: titleDisplayMode, token: query)
                }
        }
        return browser.orderedGroups(matches, title: groupTitle, count: {
            store.catalog.books(inVersionGroup: $0).count
        }, recommendations: recommendationCount)
    }

    private func recommendationCount(_ group: BookVersionGroup) -> Int {
        group.databaseID.flatMap { store.catalog.addToVersionGroupRecommendationCounts[$0] } ?? 0
    }

    private var selectedGroupMemberBooks: [LibraryBook] {
        _ = store.catalog.derivedDataRevision
        return selectedGroup.map(store.catalog.books(inVersionGroup:)) ?? []
    }

    private func openGroup(_ target: String) {
        cancelReview()
        if !filteredVersionGroups.contains(where: { $0.id == target }) { listPanel.regular.query = "" }
        listPanel.regular.anchor = target
        store.catalog.selectedVersionGroupID = target
    }

    var body: some View {
        splitContent
            .onChange(of: requestedGroupID, initial: true) { _, target in
                guard let target else { return }
                openGroup(target)
                requestedGroupID = nil
            }
            .onChange(of: review.side != nil || browser.preferences.versionComparisonVisible, initial: true) { _, comparing in
                browser.comparing = comparing
            }
            .onChange(of: browser.preferences.versionComparisonVisible) { _, comparing in
                if !comparing, let selectedMemberID { memberAnchor = selectedMemberID }
            }
            .onAppear {
                if let detailMemberID, selectedGroupMemberBooks.contains(where: { $0.id == detailMemberID }) {
                    listPanel.regular.anchor = selectedGroup?.id
                    memberAnchor = detailMemberID
                    selectedMemberID = detailMemberID
                }
                if detailMemberID == nil, review.side == nil, store.catalog.selectedVersionGroupID == nil {
                    store.catalog.selectedVersionGroupID = filteredVersionGroups.first?.id ?? store.catalog.versionGroups.first?.id
                } else if let selectedGroup, let id = selectedGroup.databaseID,
                          recommendationCount(selectedGroup) != store.catalog.addToSelectedVersionGroupRecommendations.filter({
                              $0.recommendation.targetVersionGroupID == id
                          }).count {
                    store.catalog.reloadAddToSelectedVersionGroupRecommendationsAsync()
                }
            }
            .onChange(of: store.catalog.selectedVersionGroupID) { _, _ in
                listPanel.showingSuggestions = false
                memberAnchor = nil
                selectedMemberID = nil
                memberToRemove = nil
                candidatePanel.clearPosition()
                store.catalog.reloadAddToSelectedVersionGroupRecommendationsAsync()
            }
            .onChange(of: selectedGroupMemberBooks.map(\.id)) { _, ids in
                if let selectedMemberID, !ids.contains(selectedMemberID) { self.selectedMemberID = nil }
            }
    }

    private var splitContent: some View {
        ManagementWorkspace(browser: browser) {
            versionListColumn.disabled(review.saving)
        } center: {
            if review.side != nil {
                reviewPanel
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    OrganizationSaveStatusView(store: store.catalog, localizer: localizer)
                    memberColumn
                }
            }
        } right: {
            candidateColumn.disabled(review.saving)
        }
        .modifier(ManagementReviewNavigation(
            state: review, source: reviewSource, browser: browser,
            left: listPanel, right: candidatePanel, groupID: store.catalog.selectedVersionGroupID
        ))
        .confirmationDialog(
            localizer.string(.remove),
            isPresented: Binding(
                get: { memberToRemove != nil },
                set: { if !$0 { memberToRemove = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(localizer.string(.remove), role: .destructive) {
                if let memberToRemove { removeMember(memberToRemove) }
                memberToRemove = nil
            }
            Button(localizer.string(.cancel), role: .cancel) { memberToRemove = nil }
        } message: {
            if let memberToRemove {
                Text(localizer.removeFinalVersionMemberConfirmation(
                    title: BookTitleFormatter.displayTitle(for: memberToRemove, mode: titleDisplayMode)
                ))
            }
        }
        .confirmationDialog(
            localizer.string(.deleteVersionGroup),
            isPresented: Binding(
                get: { groupToDelete != nil },
                set: { if !$0 { groupToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(localizer.string(.deleteVersionGroup), role: .destructive) {
                if let groupToDelete { store.catalog.deleteVersionGroup(groupToDelete) }
                groupToDelete = nil
            }
            Button(localizer.string(.cancel), role: .cancel) { groupToDelete = nil }
        } message: {
            if let groupToDelete {
                Text(localizer.deleteVersionGroupConfirmation(
                    title: groupTitle(groupToDelete),
                    count: store.catalog.books(inVersionGroup: groupToDelete).count
                ))
            }
        }
        .background { Color(nsColor: .windowBackgroundColor).ignoresSafeArea(.container, edges: .top) }
        .navigationTitle(localizer.string(.versionManagement))
    }

    @ViewBuilder
    private var memberColumn: some View {
        if let group = selectedGroup {
            let members = selectedGroupMemberBooks
            header(for: group)
            Group {
                if members.isEmpty {
                    ManagementUnavailableView(
                        title: localizer.string(.emptyVersionGroup),
                        systemImage: "square.2.layers.3d",
                        description: localizer.string(.versionManagementDescription)
                    )
                } else if browser.preferences.versionComparisonVisible {
                    VersionComparisonView(
                        books: members, titleDisplayMode: titleDisplayMode,
                        localizer: localizer, onSelect: onSelect,
                        selectedID: selectedMemberID,
                        onSelectMember: { selectedMemberID = $0 },
                        onOpenReader: onOpenReader,
                        onSetPrimary: { store.catalog.setPrimaryVersion($0) }
                    )
                } else {
                    memberList(members)
                }
            }
            .id(group.id)
            Text(localizer.versionBookCount(members.count))
                .font(.callout).monospacedDigit()
                .padding(.horizontal, 13)
                .frame(height: 34)
                .glassEffect(.regular, in: .capsule)
                .padding(.leading, 6)
                .padding(.bottom, 2)
                .accessibilityIdentifier("version-count")
        } else {
            ManagementUnavailableView(
                title: localizer.string(.selectVersionGroup),
                systemImage: "square.2.layers.3d",
                description: localizer.string(.versionManagementDescription)
            )
        }
    }

    private func header(for group: BookVersionGroup) -> some View {
        let title = groupTitle(group)
        return HStack(spacing: 10) {
            Text(title)
                .font(.title2.bold())
                .lineLimit(2)
                .help(title)
                .frame(maxWidth: .infinity, alignment: .leading)
            Picker(localizer.string(.versionManagement), selection: Bindable(browser.preferences).versionComparisonVisible) {
                Text(localizer.string(.members)).tag(false)
                Text(localizer.string(.managementCompare)).tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityIdentifier("version-mode")
            Menu {
                Button(role: .destructive) { groupToDelete = group } label: {
                    Label(localizer.string(.deleteVersionGroup), systemImage: "trash")
                }
                .disabled(store.catalog.savingOrganizationKeys.contains("version:\(group.id)"))
            } label: {
                Label(localizer.string(.managementMoreActions), systemImage: "ellipsis")
            }
            .labelStyle(.iconOnly)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(localizer.string(.managementMoreActions))
            .accessibilityIdentifier("version-more")
        }
        .padding(.horizontal, 6)
    }

    private func memberList(_ members: [LibraryBook]) -> some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(members) { book in
                    VersionMemberCard(
                        store: store, book: book, titleDisplayMode: titleDisplayMode, localizer: localizer,
                        isSelected: selectedMemberID == book.id, onSelect: onSelect, onOpenReader: onOpenReader,
                        onSelectMember: { selectedMemberID = book.id }, onRemove: { requestMemberRemoval(book) }
                    )
                }
            }
            .scrollTargetLayout()
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
        }
        .scrollPosition(id: $memberAnchor)
        .onExitCommand { if !browser.dismissOverlay() { selectedMemberID = nil } }
    }

    private func groupTitle(_ group: BookVersionGroup) -> String {
        let members = store.catalog.books(inVersionGroup: group)
        if let primary = members.first(where: \.isPrimaryVersion) ?? members.first {
            return BookTitleFormatter.displayTitle(for: primary, mode: titleDisplayMode)
        }
        return localizer.string(.emptyVersionGroup)
    }

    private func removeMember(_ book: LibraryBook) {
        guard let group = selectedGroup,
              selectedGroupMemberBooks.contains(where: { $0.id == book.id }) else { return }
        let members = selectedGroupMemberBooks
        let primaryID = members.first(where: \.isPrimaryVersion)?.id
        let labels = members.map { ($0, store.catalog.versionLabels(for: $0)) }
        store.catalog.removeBookFromVersionGroup(book)
        if selectedMemberID == book.id { selectedMemberID = nil }
        undoManager?.registerUndo(withTarget: store.catalog) { target in
            if members.count > 2, let currentGroup = target.versionGroup(id: group.id) {
                target.addBook(target.book(id: book.id) ?? book, toVersionGroup: currentGroup)
            } else {
                let ordered = members.sorted { $0.id == primaryID && $1.id != primaryID }
                target.createVersionGroup(with: ordered.map { target.book(id: $0.id) ?? $0 })
            }
            for (member, previousLabels) in labels where !previousLabels.isEmpty {
                target.setVersionLabels(previousLabels, for: target.book(id: member.id) ?? member)
            }
            if let primaryID, let primary = target.book(id: primaryID) {
                target.setPrimaryVersion(primary)
            }
        }
    }

    private func requestMemberRemoval(_ book: LibraryBook) {
        guard selectedGroupMemberBooks.contains(where: { $0.id == book.id }) else { return }
        if selectedGroupMemberBooks.count == 2 {
            memberToRemove = book
        } else {
            removeMember(book)
        }
    }

    private var reviewSource: ManagementReviewSource<VersionRecommendationPreview> {
        ManagementReviewSource(
            ids: { side in
                (side == .left ? filteredCreateSuggestions : filteredAddSuggestions).map(\.id)
            },
            resolve: { side, id in
                let creating = side == .left
                let items = creating ? store.catalog.createVersionGroupRecommendations
                    : store.catalog.addToSelectedVersionGroupRecommendations
                guard let item = items.first(where: { $0.id == id }), !item.books.isEmpty else { return nil }
                let target = creating ? nil : selectedGroup
                guard creating || (target != nil && target?.databaseID == item.recommendation.targetVersionGroupID) else {
                    return nil
                }
                return VersionRecommendationPreview(
                    item: item, group: target, existing: creating ? [] : selectedGroupMemberBooks
                )
            },
            decide: { preview, accept, finish in
                store.catalog.reviewVersions(preview, accept: accept, completion: finish)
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

    private func suggestionReasons(_ item: VersionRecommendationDisplayItem) -> String {
        item.recommendation.reasons.map { localizer.versionRecommendationReason($0) }.joined(separator: " · ")
    }

    private func previewTitle(_ preview: VersionRecommendationPreview) -> String {
        guard let primary = preview.books.first(where: \.isPrimaryVersion) else {
            return localizer.string(.emptyVersionGroup)
        }
        return BookTitleFormatter.displayTitle(for: primary, mode: titleDisplayMode)
    }

    private var reviewPanel: some View {
        ManagementReviewPanel(
            browser: browser, state: review, source: reviewSource, localizer: localizer, title: previewTitle,
            reasons: { suggestionReasons($0.item) }, onCancel: cancelReview, onOpen: openGroup,
            canAccept: review.preview?.hasSeriesConflict == false
        ) { preview in
            VStack(alignment: .leading, spacing: 8) {
                if preview.hasSeriesConflict {
                    Label(localizer.string(.managementReviewSeriesConflict), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                VersionComparisonView(
                    books: preview.books, titleDisplayMode: titleDisplayMode, localizer: localizer,
                    onSelect: onSelect, proposedID: preview.group == nil ? nil : preview.item.books.first?.id
                )
            }
        }
    }

    private var filteredAddSuggestions: [VersionRecommendationDisplayItem] {
        guard let groupID = selectedGroup?.databaseID else { return [] }
        let query = candidatePanel.suggestions.query
        let token = managementSearchToken(query)
        return store.catalog.addToSelectedVersionGroupRecommendations.filter { item in
            guard item.recommendation.targetVersionGroupID == groupID else { return false }
            return token.isEmpty || item.books.contains {
                managementMatchesTitle($0, mode: titleDisplayMode, token: token)
                    || store.catalog.matchesManagementCreator($0, query: query)
            }
        }
    }

    private var candidateColumn: some View {
        let items = filteredAddSuggestions
        return ManagementCandidatePanel(
            browser: browser, state: candidatePanel, catalog: store.catalog, groupID: selectedGroup?.databaseID,
            titleDisplayMode: titleDisplayMode, isTagTranslationEnabled: isTagTranslationEnabled,
            pageSize: $candidatePageSize, localizer: localizer,
            suggestionIDs: items.map(\.id), totalSuggestions: store.catalog.addToSelectedVersionGroupRecommendations.count,
            onSuggestion: { chooseSuggestion(.right, $0) },
            onSelect: onSelect,
            onAdd: { book in
                if let group = selectedGroup { store.catalog.addBook(book, toVersionGroup: group) }
            }
        ) {
            ManagementExpandableScrollList(
                items: items, context: .init(groupID: selectedGroup?.databaseID), usesGlassPreview: true,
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

    private var filteredCreateSuggestions: [VersionRecommendationDisplayItem] {
        let token = managementSearchToken(listPanel.suggestions.query)
        return store.catalog.createVersionGroupRecommendations.filter { item in
            token.isEmpty || item.books.contains { managementMatchesTitle($0, mode: titleDisplayMode, token: token) }
        }
    }

    private var versionListColumn: some View {
        let items = filteredCreateSuggestions
        return ManagementGroupPanel(
            browser: browser, state: listPanel, series: false, localizer: localizer,
            ids: filteredVersionGroups.map(\.id), total: store.catalog.versionGroups.count,
            suggestionIDs: items.map(\.id), totalSuggestions: store.catalog.createVersionGroupRecommendations.count,
            selectedID: store.catalog.selectedVersionGroupID,
            onSelect: openGroup,
            onSuggestion: { chooseSuggestion(.left, $0) }
        ) { id in
            if let group = store.catalog.versionGroup(id: id) {
                ManagementGroupListRow(
                    title: groupTitle(group),
                    memberCountText: localizer.versionBookCount(store.catalog.books(inVersionGroup: group).count),
                    recommendationCount: recommendationCount(group), isSelected: store.catalog.selectedVersionGroupID == id,
                    isSaving: store.catalog.savingOrganizationKeys.contains("version:\(id)"), localizer: localizer
                )
            }
        } suggestions: {
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(items) { item in
                        if let book = item.books.first {
                            ManagementSuggestionRow(
                                id: item.id, book: book,
                                title: BookTitleFormatter.displayTitle(for: book, mode: titleDisplayMode),
                                subtitle: localizer.versionBookCount(item.books.count),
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
}
