// 收藏页沿用已标记书籍的展示顺序和版本组同步行为。

import SwiftUI

struct FavoriteManagementView: View {
    @Bindable var store: CatalogStore
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onSelect: (LibraryBook) -> Void

    private var books: [LibraryBook] {
        store.favoriteManagementBooks
    }

    var body: some View {
        VStack(spacing: 0) {
            if books.isEmpty {
                ContentUnavailableView(
                    localizer.string(.noBooks),
                    systemImage: "heart",
                    description: Text(localizer.string(.importedBooksDescription))
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FavoriteManagementResults(
                    books: books,
                    layout: store.favoriteManagementLayout,
                    titleDisplayMode: titleDisplayMode,
                    localizer: localizer,
                    onSelect: onSelect,
                    onRemove: { book in
                        store.toggleMarked(for: book)
                    }
                )
            }
        }
        .background { Color(nsColor: .windowBackgroundColor).ignoresSafeArea(.container, edges: .top) }
        .safeAreaInset(edge: .bottom, alignment: .leading, spacing: 0) {
            Text(localizer.collectionBookCount(books.count))
                .font(.callout).monospacedDigit()
                .padding(.horizontal, 13)
                .frame(height: 34)
                .glassEffect(.regular, in: .capsule)
                .accessibilityIdentifier("favorites-count")
                .padding(.leading, 18)
                .padding(.bottom, 14)
        }
        .navigationTitle(localizer.string(.favorites))
        .focusedSceneValue(\.nyaehViewCommands, viewCommandContext)
    }

    private var viewCommandContext: NyaEHViewCommandContext {
        NyaEHViewCommandContext(
            canIncreaseCardSize: false,
            increaseCardSize: {},
            canDecreaseCardSize: false,
            decreaseCardSize: {},
            layout: store.favoriteManagementLayout,
            setLayout: { store.favoriteManagementLayout = $0 },
            sortStrategy: nil,
            setSortStrategy: { _ in },
            searchResultSortKey: nil,
            setSearchResultSortKey: { _ in },
            sortDirection: nil,
            setSortDirection: { _ in }
        )
    }
}

extension CatalogStore {
    // The View menu still offers expanded rows. They share the toolbar’s list state.
    var favoriteToolbarLayout: SearchResultLayout {
        get { favoriteManagementLayout.isGrid ? .card : .row }
        set { favoriteManagementLayout = newValue }
    }
}

private struct FavoriteManagementResults: View {
    let books: [LibraryBook]
    let layout: SearchResultLayout
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onSelect: (LibraryBook) -> Void
    let onRemove: (LibraryBook) -> Void

    var body: some View {
        ScrollView {
            switch layout {
            case .card, .cover:
                LazyVGrid(
                    columns: [
                        GridItem(.adaptive(minimum: BookCardMetrics.default.cardWidth + 26, maximum: BookCardMetrics.default.cardWidth + 46), spacing: 22, alignment: .top)
                    ],
                    alignment: .leading,
                    spacing: 24
                ) {
                    ForEach(books) { book in
                        FavoriteBookCard(
                            book: book,
                            titleDisplayMode: titleDisplayMode,
                            localizer: localizer,
                            onSelect: onSelect,
                            onRemove: onRemove
                        )
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            case .row, .expandedRow:
                LazyVStack(spacing: 10) {
                    ForEach(books) { book in
                        FavoriteBookRow(
                            book: book,
                            isExpanded: layout == .expandedRow,
                            titleDisplayMode: titleDisplayMode,
                            localizer: localizer,
                            onSelect: onSelect,
                            onRemove: onRemove
                        )
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
            }
        }
    }
}

private struct FavoriteBookCard: View {
    let book: LibraryBook
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onSelect: (LibraryBook) -> Void
    let onRemove: (LibraryBook) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            BookCardButton(book: book, titleDisplayMode: titleDisplayMode, localizer: localizer, action: onSelect)

            HStack(spacing: 8) {
                Button {
                    onSelect(book)
                } label: {
                    Label(localizer.string(.details), systemImage: "sidebar.right")
                }

                Button(role: .destructive) {
                    onRemove(book)
                } label: {
                    Label(localizer.string(.remove), systemImage: "heart.slash")
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .controlSize(.small)
            .frame(width: BookCardMetrics.default.cardWidth, alignment: .leading)
        }
        .padding(12)
        .favoriteGlassPanel(cornerRadius: 16, material: .thinMaterial, interactive: true)
    }
}

private struct FavoriteBookRow: View {
    let book: LibraryBook
    let isExpanded: Bool
    let titleDisplayMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onSelect: (LibraryBook) -> Void
    let onRemove: (LibraryBook) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                onSelect(book)
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    BookCoverThumbnail(
                        book: book,
                        width: isExpanded ? 60 : 44,
                        height: isExpanded ? 82 : 60,
                        cornerRadius: 6
                    )

                    VStack(alignment: .leading, spacing: isExpanded ? 6 : 4) {
                        Text(BookTitleFormatter.displayTitle(for: book, mode: titleDisplayMode))
                            .font(.headline)
                            .lineLimit(isExpanded ? 2 : 1)

                        Text(book.filepath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(isExpanded ? 2 : 1)

                        if isExpanded {
                            HStack(spacing: 8) {
                                BookStatusBadge(status: book.status, exist: book.exist, localizer: localizer)
                                if let pages = book.pages {
                                    Text("\(localizer.string(.pages)): \(pages)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 12)

            if !isExpanded {
                BookStatusBadge(status: book.status, exist: book.exist, localizer: localizer)
            }

            Button {
                onSelect(book)
            } label: {
                Label(localizer.string(.details), systemImage: "sidebar.right")
            }
            .help(localizer.string(.details))

            Button(role: .destructive) {
                onRemove(book)
            } label: {
                Label(localizer.string(.remove), systemImage: "heart.slash")
            }
            .help(localizer.string(.remove))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, isExpanded ? 12 : 8)
        .labelStyle(.iconOnly)
        .controlSize(.small)
        .favoriteGlassPanel(cornerRadius: 16, material: .thinMaterial, interactive: true)
    }
}

private extension View {
    @ViewBuilder
    func favoriteGlassPanel(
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
                .shadow(color: .black.opacity(0.05), radius: 12, x: 0, y: 5)
        }
    }
}
