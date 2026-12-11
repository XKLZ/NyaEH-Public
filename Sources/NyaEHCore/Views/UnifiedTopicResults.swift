import SwiftUI

struct UnifiedTopicFooter: View {
    @Binding var page: Int
    @Binding var pageSize: Int
    let count: Int
    let countLabel: String
    let localizer: AppLocalizer

    var body: some View {
        FloatingPaginationDock(page: $page, pageSize: $pageSize, itemCount: count,
                               showsPagination: FloatingPaginationPresentation.showsPagination(itemCount: count),
                               showsTrailingPanel: false, showsCompactMenu: false,
                               keepsLeadingStatusVisible: true, localizer: localizer) {
            Text(countLabel)
                .font(.callout).foregroundStyle(.primary)
                .monospacedDigit().fixedSize()
                .accessibilityIdentifier("unified.scope.count")
        } trailingContent: {
            EmptyView()
        } compactActions: {
            EmptyView()
        }
        .environment(\.floatingPanelsOverArtwork, true)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("unified.footer")
    }
}

/// The topic owns the vertical scroller so both the Hero and these cells use the same viewport.
struct UnifiedTopicResults: View {
    let slots: [WorkTopicBookSlot]
    let layout: SearchResultLayout
    let page: Int
    let pageSize: Int
    let catalog: CatalogStore
    let titleDisplayMode: BookTitleDisplayMode
    let isTagTranslationEnabled: Bool
    let localizer: AppLocalizer
    let onSelectBook: (LibraryBook) -> Void

    @State private var showsFullMetadata = true
    @FocusState private var focusedRow: SearchPreviewTarget?
    private let metrics = BookCardMetrics.default

    var body: some View {
        let visible = Pagination.pageItems(slots, page: page, pageSize: pageSize)
        Group {
            if visible.isEmpty {
                ContentUnavailableView(localizer.string(.noBooks), systemImage: "books.vertical")
            } else {
                switch layout {
                case .cover, .card:
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: metrics.gridMinimumWidth,
                                                           maximum: metrics.gridMaximumWidth),
                                                 spacing: 12, alignment: .topLeading)],
                              alignment: .leading, spacing: 18) {
                        ForEach(visible) { slot in
                            gridCell(slot).id(slot.id)
                        }
                    }
                    .scrollTargetLayout()
                case .row, .expandedRow:
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { slot in
                            VStack(spacing: 0) {
                                listCell(slot)
                                Divider()
                            }
                            .id(slot.id)
                        }
                    }
                    .scrollTargetLayout()
                }
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= SearchCompactRowMetrics.fullMetadataWidth } action: {
            showsFullMetadata = $0
        }
    }

    @ViewBuilder private func gridCell(_ slot: WorkTopicBookSlot) -> some View {
        if layout == .cover {
            PureCoverBook(book: slot.book, titleDisplayMode: titleDisplayMode, localizer: localizer,
                          metrics: metrics, coverHeight: SearchExpandedRowMetrics.coverHeight,
                          cornerRadius: SearchExpandedRowMetrics.coverCornerRadius,
                          accessibilityPrefix: "unified.cover.", action: onSelectBook)
        } else {
            BookCardButton(book: slot.book, titleDisplayMode: titleDisplayMode, localizer: localizer,
                           metrics: metrics, action: onSelectBook)
                .overlay(alignment: .topLeading) {
                    if let claim = slot.claim, claim.source == .automatic {
                        WorkCharacterClaimBadge(claim: claim, localizer: localizer).padding(5)
                    }
                }
                .workCharacterClaimHint(slot.claim, localizer: localizer)
        }
    }

    private func listCell(_ slot: WorkTopicBookSlot) -> some View {
        let book = catalog.bookForCard(slot.book)
        let title = BookTitleFormatter.displayTitle(for: book, mode: titleDisplayMode)
        return Group {
            if layout == .row {
                SearchCompactResultRow(target: .book(book.id), focus: $focusedRow, title: title,
                                       isMatched: false, onActivate: { onSelectBook(book) }, onPreview: {}) {
                    SearchResultBookMetadataStrip(book: book, showsDateAndRating: showsFullMetadata, localizer: localizer,
                                                  onToggleMarked: { catalog.setCardMarked(!book.mark, book: book) })
                }
            } else {
                UnifiedTopicExpandedRow(book: book, catalog: catalog, translates: isTagTranslationEnabled,
                                        title: title, localizer: localizer, open: { onSelectBook(book) })
            }
        }
        .contextMenu { bookMenu(book) }
        .workCharacterClaimHint(slot.claim, localizer: localizer)
    }

    private func bookMenu(_ book: LibraryBook) -> some View {
        BookCardMenu(book: book, titleDisplayMode: titleDisplayMode, localizer: localizer, selection: nil,
                     beforeNavigation: nil, showDetail: onSelectBook)
    }
}

private struct UnifiedTopicExpandedRow: View {
    let book: LibraryBook
    let catalog: CatalogStore
    let translates: Bool
    let title: String
    let localizer: AppLocalizer
    let open: () -> Void
    @State private var showsTags = false

    var body: some View {
        SearchExpandedBookRow(book: book, isMatched: false, catalog: catalog, isTagTranslationEnabled: translates,
                              title: title, localizer: localizer, showsAllTags: showsTags, onSelect: open,
                              onToggleMarked: { catalog.setCardMarked(!book.mark, book: book) },
                              onToggleTags: { showsTags.toggle() })
    }
}
