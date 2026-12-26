import Foundation

/// A series position belongs to a whole version group. The edition shown for
/// that position is a browsing decision only, and never changes the primary.
struct BookDetailSeries {
    let books: [LibraryBook]
    let index: Int?

    init(_ books: [LibraryBook], currentID: LibraryBook.ID) {
        self.books = books
        index = books.firstIndex { $0.id == currentID }
    }

    var previous: LibraryBook? { neighbor(-1) }
    var next: LibraryBook? { neighbor(1) }

    private func neighbor(_ delta: Int) -> LibraryBook? {
        guard let index, books.indices.contains(index + delta) else { return nil }
        return books[index + delta]
    }
}

enum BookDetailRelatedResolver {
    static func versions(of current: LibraryBook, ordered: [LibraryBook]) -> [LibraryBook] {
        guard let group = current.versionGroupID else { return [] }
        return ordered.filter { $0.versionGroupID == group && $0.isUserHidden == current.isUserHidden }
    }

    /// The catalog supplies its existing series and edition indexes in their
    /// saved order. Strict timestamp comparison preserves edition order on ties.
    static func series(
        of current: LibraryBook,
        ordered: [LibraryBook],
        versions: (BookVersionGroup.DatabaseID) -> [LibraryBook],
        progress: (LibraryBook) -> BookReadingState?
    ) -> [LibraryBook] {
        guard let collection = current.collectionID else { return [] }
        var seen: Set<BookVersionGroup.DatabaseID> = []
        return ordered.compactMap { member in
            guard member.collectionID == collection, member.isUserHidden == current.isUserHidden else { return nil }
            guard let group = member.versionGroupID else { return member }
            guard seen.insert(group).inserted else { return nil }
            if group == current.versionGroupID { return current }
            let visible = Self.versions(of: member, ordered: versions(group)).filter { $0.collectionID == collection }
            var latest: LibraryBook?
            for edition in visible {
                guard let state = progress(edition), !state.isCompleted, state.currentPageIndex > 0 else { continue }
                if latest == nil || (edition.lastReadAt ?? .min) > (latest?.lastReadAt ?? .min) {
                    latest = edition
                }
            }
            return latest ?? visible.first(where: \.isPrimaryVersion) ?? visible.first
        }
    }
}
