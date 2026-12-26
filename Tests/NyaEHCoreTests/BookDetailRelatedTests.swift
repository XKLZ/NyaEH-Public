import Testing
@testable import NyaEHCore

struct BookDetailRelatedTests {
    private func book(_ id: Int64, _ group: Int64? = nil, primary: Bool = true,
                      hidden: Bool = false, at time: Int64? = nil) -> LibraryBook {
        LibraryBook(databaseID: id, title: "Book", hash: "\(id)", filepath: "/qa/\(id).cbz",
                    collectionID: 1, versionGroupID: group, isPrimaryVersion: primary,
                    hiddenBook: !primary, isUserHidden: hidden, lastReadAt: time)
    }

    @Test func preservesSlotsAndUsesMostRecentUnfinishedVisibleEdition() {
        let current = book(2, 10, primary: false)
        let versions = [book(3, 20), book(5, 20, primary: false, at: 12), book(4, 20, primary: false, at: 11),
                        book(6, 20, primary: false, at: 13), book(7, 20, primary: false, hidden: true, at: 18),
                        book(8, 20, primary: false, at: 19)]
        let ordered = [book(9), book(1, 10), current] + versions
        let resolved = BookDetailRelatedResolver.series(of: current, ordered: ordered, versions: { _ in versions }) {
            BookReadingState(bookID: $0.databaseID!, currentPageIndex: $0.id == "8" ? 0 : 2,
                             totalPages: 20, updatedAt: 100, completedAt: $0.id == "6" ? 90 : nil)
        }
        #expect(resolved.map(\.id) == ["9", "2", "5"])
        let series = BookDetailSeries(resolved, currentID: current.id)
        #expect(series.previous?.id == "9")
        #expect(series.next?.id == "5")
        #expect(BookDetailSeries(resolved, currentID: "9").previous == nil)
        #expect(BookDetailSeries(resolved, currentID: "5").next == nil)
    }

    @Test func hiddenPrimaryAndTiesRespectVersionOrder() {
        let current = book(1)
        let versions = [book(2, 11, hidden: true), book(4, 11, primary: false, at: 12),
                        book(3, 11, primary: false, at: 12)]
        let ordered = [current, book(8, hidden: true)] + versions.reversed()
        for reading in [true, false] {
            let result = BookDetailRelatedResolver.series(of: current, ordered: ordered, versions: { _ in versions }) {
                reading ? BookReadingState(bookID: $0.databaseID!, currentPageIndex: 4, totalPages: 0, updatedAt: 93) : nil
            }
            #expect(result.map(\.id) == ["1", "4"])
        }
        let hidden = BookDetailRelatedResolver.series(of: versions[0], ordered: ordered,
                                                      versions: { _ in versions }, progress: { _ in nil })
        #expect(hidden.map(\.id) == ["8", "2"])
    }

    @Test func comparisonPinsCurrentWithoutTransferringHiddenPrimaryStatus() {
        let current = book(3, 11, primary: false)
        let editions = [book(1, 11, hidden: true), book(2, 11, primary: false), current]
        let visible = BookDetailRelatedResolver.versions(of: current, ordered: editions)
        let comparison = VersionComparison(books: visible, mode: .originalTitle, localizer: .init(language: .en),
                                           detailBookID: current.id)
        #expect(comparison.primary == nil)
        #expect(comparison.pinned == current)
        #expect(comparison.others.map(\.id) == ["2"])
        #expect(BookDetailRelatedResolver.versions(of: editions[0], ordered: editions) == [editions[0]])
    }
}
