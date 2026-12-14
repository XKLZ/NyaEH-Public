import Foundation

enum ManagementReviewResult: Equatable, Sendable {
    case success(createdID: String?)
    case failed(String)
    case stale
}

/// The read-only preview and the write path share the same naming and ordering rules.
struct SeriesRecommendationPreview: Equatable, Sendable {
    let item: CollectionRecommendationDisplayItem
    let collection: BookCollection?
    let existing: [LibraryBook]
    let insertAtStart: Bool
    let name: String
    let books: [LibraryBook]
    var orderedIDs: [Int64] { books.compactMap(\.databaseID) }

    init(item: CollectionRecommendationDisplayItem, collection: BookCollection?, existing: [LibraryBook], fallbackName: String) {
        self.item = item
        self.collection = collection
        self.existing = existing
        name = collection?.name ?? Self.inferredName(item.books, fallbackName: fallbackName)
        let members: [LibraryBook]
        let fallback: [LibraryBook]
        if collection != nil, let book = item.books.first {
            let remaining = existing.filter { $0.id != book.id }
            members = remaining + [book]
            insertAtStart = item.recommendation.reasons.contains("implicitFirstVolume")
                && SeriesTitleAnalysis(title: book.titleJpn ?? book.title)?.isCleanUnnumbered == true
            fallback = insertAtStart ? [book] + remaining : members
        } else {
            insertAtStart = false
            members = item.books.filter(\.isPrimaryVersion)
            fallback = members
        }
        if let plan = SeriesOrdinalResolver.sortPlan(for: members, policy: .confirmedCollection) {
            let indexed = Dictionary(members.compactMap { book in book.databaseID.map { ($0, book) } },
                                     uniquingKeysWith: { first, _ in first })
            books = plan.orderedPrimaryBookIDs.compactMap { indexed[$0] }
        } else {
            books = fallback
        }
    }

    static func inferredName(_ books: [LibraryBook], fallbackName: String) -> String {
        let titles = books.map { BookTitleFormatter.compactTitle($0.titleJpn ?? $0.title) }
            .filter { !$0.isEmpty }
        guard let first = titles.first else {
            return fallbackName
        }
        let prefix = titles.dropFirst().reduce(first) { partial, title in
            String(partial.commonPrefix(with: title, options: [.caseInsensitive, .widthInsensitive]))
        }
        let cleaned = prefix
            .replacingOccurrences(of: #"[0-9０-９一二三四五六七八九十百零〇]+$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? fallbackName : cleaned
    }
}

/// Ordering is significant. A new group promotes the first recommendation member.
/// Existing labels and the current primary survive an addition.
struct VersionRecommendationPreview: Equatable, Sendable {
    let item: VersionRecommendationDisplayItem
    let group: BookVersionGroup?
    let existing: [LibraryBook]
    let books: [LibraryBook]
    var hasSeriesConflict: Bool { Set(books.compactMap(\.collectionID)).count > 1 }

    init(item: VersionRecommendationDisplayItem, group: BookVersionGroup?, existing: [LibraryBook]) {
        self.item = item
        self.group = group
        self.existing = existing
        books = existing + item.books.enumerated().map { index, original in
            var copy = original
            copy.isPrimaryVersion = Self.isPrimary(index: index, emptyGroup: existing.isEmpty, promoteFirst: group == nil)
            let labels = Self.automaticLabels(for: original)
            if !labels.isEmpty { copy.versionLabel = VersionLabelFormatter.displayText(for: labels) }
            return copy
        }
    }

    static func automaticLabels(for book: LibraryBook) -> [String] {
        guard book.versionLabel?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true else { return [] }
        return VersionLabelFormatter.normalizedLabels(VersionLabelClassifier.labels(for: book))
    }

    static func isPrimary(index: Int, emptyGroup: Bool, promoteFirst: Bool) -> Bool {
        index == 0 && (emptyGroup || promoteFirst)
    }
}
