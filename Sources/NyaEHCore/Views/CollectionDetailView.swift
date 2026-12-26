// 本文件实现合集详情页的轻量容器，成员数据和打开行为仍由 Store 与上层导航持有。

import SwiftUI

struct CollectionDetailView: View {
    @Bindable var store: OrganizationStore
    let collection: BookCollection?
    var sourceBookID: LibraryBook.ID?
    let titleDisplayMode: BookTitleDisplayMode
    @Binding var pageSize: Int
    let localizer: AppLocalizer
    let onSelect: (LibraryBook) -> Void

    @State private var page = 1

    var body: some View {
        Group {
            if let collection {
                VStack(spacing: 0) {
                        let source = sourceBookID.flatMap { store.catalog.book(id: $0) }
                        let books = members(in: collection, from: source)
                        ScrollView {
                            LazyVGrid(
                                columns: [
                                    GridItem(.adaptive(minimum: BookCardMetrics.default.gridMinimumWidth, maximum: BookCardMetrics.default.gridMaximumWidth), spacing: 22, alignment: .top)
                                ],
                                alignment: .leading,
                                spacing: 24
                            ) {
                                ForEach(Pagination.pageItems(books, page: page, pageSize: pageSize)) { book in
                                    BookCardButton(
                                        book: book,
                                        titleDisplayMode: titleDisplayMode,
                                        localizer: localizer,
                                        action: onSelect
                                    )
                                }
                            }
                            .environment(\.bookCardsShowUserHidden, source?.isUserHidden ?? false)
                            .padding(24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }

                        Divider()

                        PaginationControls(
                            page: $page,
                            pageSize: $pageSize,
                            itemCount: books.count,
                            localizer: localizer
                        )
                        .padding(12)
                }
                .navigationTitle(collection.name)
                .onChange(of: collection.id) { _, _ in
                    page = 1
                }
                .onChange(of: pageSize) { _, _ in
                    page = 1
                }
            } else {
                ContentUnavailableView(
                    localizer.string(.selectCollection),
                    systemImage: "rectangle.stack",
                    description: Text(localizer.string(.collectionManagementDescription))
                )
            }
        }
    }

    private func members(in collection: BookCollection, from source: LibraryBook?) -> [LibraryBook] {
        guard sourceBookID != nil else { return store.catalog.displayBooks(in: collection) }
        guard let source, source.collectionID == collection.databaseID else { return [] }
        return store.catalog.detailCollectionRelatedBooks(for: source)
    }
}
