import Testing
import SwiftUI
@testable import NyaEHCore

struct UnifiedTopicResultsTests {
    @Test("The expanded Hero occupies five eighths of the viewport and grows in tall windows")
    func heroHeight() {
        for (height, expanded): (CGFloat, CGFloat) in [(320, 225), (560, 350), (738, 461.25), (960, 600), (1440, 900)] {
            let viewport = UnifiedTopicViewport(size: CGSize(width: 960, height: height))
            #expect(viewport.heroHeight(at: 0) == 76)
            #expect(viewport.heroHeight(at: 1) == expanded)
        }
    }

    @MainActor
    @Test("A retiring toolbar binding remains valid after dismissal without changing a new visit")
    func retiringLayoutMenu() throws {
        var current: UnifiedTopicVisit? = UnifiedTopicVisit(entry: .work(11))
        let menu = UnifiedTopicLayoutMenu(visit: try #require(current), localizer: AppLocalizer(language: .en))
        let layout = menu.$visit.layout
        layout.wrappedValue = .cover
        current = nil
        #expect(layout.wrappedValue == .cover)
        current = UnifiedTopicVisit(entry: .work(11))
        layout.wrappedValue = .expandedRow
        #expect(current?.layout == .card)
    }

    @MainActor
    @Test("A book covers its topic visit until the topic leaves the navigation path")
    func formalRouteKeepsTheCompletedSelection() throws {
        let routes = WorkDetailRouteScrollOffsetStore()
        let topic = LibraryRoute.workDetail(11)
        let path = [topic, LibraryRoute.bookDetail("book-42")]
        let visit = try #require(routes.topicVisit(for: topic))
        let location = UnifiedTopicLocation.character(22, .work(11))
        visit.location = location
        visit.layout = .row
        visit.expansion = 0.45
        visit.selectedByWork[11] = 22
        visit.pageByLocation[location] = 2
        visit.reading.positions[location] = .init(depth: 310, layout: .row, pageSize: 30, page: 2, width: 800)
        routes.pruneAfterPathChange(oldPath: [topic], newPath: path)
        routes.pruneAfterPathChange(oldPath: path, newPath: [topic])
        let restored = try #require(routes.topicVisit(for: topic))
        #expect(restored === visit)
        #expect(restored.location == location)
        #expect(restored.reading.positions[location]?.depth == 310)
        #expect(routes.topicVisit(for: .characterDetail(11))?.entry == .character(11))
        #expect(routes.topicVisit(for: .bookDetail("book-42")) == nil)
        routes.pruneAfterPathChange(oldPath: [topic], newPath: [])
        let fresh = try #require(routes.topicVisit(for: topic))
        #expect(fresh !== visit)
        #expect(fresh.location == nil && fresh.expansion == 0 && fresh.reading.positions.isEmpty)
    }

    @Test("Direct character entry distinguishes unspecified, one known work, and unmatched editions")
    func initialCharacterScope() {
        func section(_ id: Int64) -> CharacterWorkBookSection {
            let tag = TagDisplaySummary(id: id, namespace: "parody", name: "work", rawValue: "parody:work",
                                        displayName: "work", count: 1)
            return .init(work: tag, books: [])
        }
        let unmatched = CharacterWorkBookSection(work: nil, books: [])
        #expect(UnifiedWorkScope.initial(for: []) == .unmatched)
        #expect(UnifiedWorkScope.initial(for: [unmatched]) == .unmatched)
        #expect(UnifiedWorkScope.initial(for: [unmatched, section(11)]) == .work(11))
        #expect(UnifiedWorkScope.initial(for: [section(11), section(12), unmatched]) == .choose)
        let contexts: Set<UnifiedTopicLocation> = [.overview(11), .character(22, .work(11)),
            .character(22, .work(12)), .character(22, .unmatched)]
        #expect(contexts.count == 4)
    }

    @Test("Overview order and representative editions are independent of character assignment")
    func overviewOrder() {
        func tag(_ id: Int64, _ namespace: String) -> TagDisplaySummary {
            TagDisplaySummary(id: id, namespace: namespace, name: "tag", rawValue: "\(namespace):tag",
                              displayName: "tag", count: 1)
        }
        func book(_ id: Int64, _ title: String, date: Int64, group: Int64? = nil, hidden: Bool = false) -> LibraryBook {
            LibraryBook(databaseID: id, title: title, hash: "hash\(id)", filepath: "/test/\(id)", date: date,
                        versionGroupID: group, isPrimaryVersion: group == nil, isUserHidden: hidden)
        }
        let first = book(1, "First", date: 100)
        let sameTitle = book(2, "First", date: 100)
        let overlap = book(10, "First", date: 100)
        let secondary = book(6, "Translated", date: 500, group: 7)
        let hiddenPending = book(5, "Hidden", date: 800, hidden: true)
        let otherSecondary = book(4, "Another edition", date: 300, group: 7)
        let visiblePending = book(7, "Pending", date: 60)
        var primary = book(3, "Primary in another work", date: 20, group: 7)
        primary.isPrimaryVersion = true
        let work = tag(80, "parody")
        let alpha = tag(100, "character")
        let beta = tag(101, "character")
        var detail = WorkDetail(work: work, sections: [
            .init(character: beta, books: [overlap, otherSecondary]),
            .init(character: alpha, books: [first, overlap, sameTitle, secondary]),
            .init(character: nil, books: [visiblePending, hiddenPending])
        ], primaryVersions: [7: primary])

        let expected = [first, sameTitle, overlap, visiblePending, primary].map(\.id)
        #expect(detail.overviewSlots.map(\.book.id) == expected)
        #expect(detail.unclassifiedBooks.map(\.id) == [visiblePending.id, hiddenPending.id])

        detail.sections = [
            .init(character: alpha, books: [first, sameTitle, overlap, secondary, visiblePending]),
            .init(character: beta, books: [overlap, otherSecondary]),
            .init(character: nil, books: [hiddenPending])
        ]
        #expect(detail.overviewSlots.map(\.book.id) == expected)

        primary.isUserHidden = true
        let updated = detail.updateVersions([primary.id: primary])
        #expect(updated)
        #expect(detail.overviewSlots.first?.book == secondary)
        #expect(detail.overviewSlots.first?.id == .versionGroup(7))
        #expect(detail.overviewSlots.count == expected.count)
    }
}
