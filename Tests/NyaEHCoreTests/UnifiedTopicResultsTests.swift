import Testing
import SwiftUI
@testable import NyaEHCore

struct UnifiedTopicResultsTests {
    @Test("Creator edge fades follow the remaining scroll distance on each side")
    func creatorEdgeFades() {
        func fades(_ x: CGFloat, _ content: CGFloat) -> CreatorSelectorFades {
            CreatorSelectorFades(visibleRect: CGRect(x: x, y: 0, width: 300, height: 66), contentWidth: content)
        }
        #expect(fades(0, 250).leading == 0 && fades(0, 250).trailing == 0)
        #expect(fades(0, 600).leading == 0 && fades(0, 600).trailing == 16)
        #expect(fades(7, 600).leading == 7 && fades(7, 600).trailing == 16)
        #expect(fades(294, 600).leading == 16 && fades(294, 600).trailing == 6)
        #expect(fades(300, 600).leading == 16 && fades(300, 600).trailing == 0)
    }

    @Test("Creator rows follow the available width including long names and the gaps between cards")
    func creatorRowCapacity() {
        func layout(_ width: CGFloat, _ ideals: [CGFloat]) -> CreatorSelectorLayout {
            CreatorSelectorLayout(width: width, count: ideals.count) { ideals[$0] }
        }
        let exactFit = layout(348, [60, 80, 65])
        #expect(exactFit.rows == 1 && exactFit.baseWidth == 112 && exactFit.height == 30)
        let belowThreshold = layout(347, [60, 80, 65])
        #expect(belowThreshold.rows == 2 && belowThreshold.columns == 2 && belowThreshold.height == 66)
        #expect(layout(418, [180, 61, 70]).baseWidth == 113)
        #expect(layout(415, [180, 61, 70]).rows == 2)
        let overflow = layout(80, [400, 60, 70])
        #expect(overflow.rows == 2 && overflow.baseWidth == 112)
        #expect(layout(80, [400]).rows == 1)
    }

    @MainActor
    @Test("creator selections and reading positions follow the work, dimension and group through book navigation")
    func creatorVisit() throws {
        let books = (1...25).map { id in
            LibraryBook(databaseID: Int64(id), title: String(format: "Edition %02d", id),
                        hash: String(id), filepath: "/book-\(id)", date: 1)
        }
        let book = books[20]
        func detail(_ id: Int64, names: [WorkCreatorTag]) -> WorkDetail {
            let work = TagDisplaySummary(id: id, namespace: "parody", name: "Work", rawValue: "parody:work",
                                         displayName: "Work", count: books.count)
            let tags = Dictionary(uniqueKeysWithValues: books.compactMap(\.databaseID).map { ($0, names) })
            return WorkDetail(work: work, sections: [.init(character: nil, books: books)], creatorTags: tags)
        }
        let a = WorkCreatorTag(id: 5, kind: .artist, name: "one name", rawValue: "artist:one name", displayName: "Same")
        let b = WorkCreatorTag(id: 6, kind: .artist, name: "another", rawValue: "artist:another", displayName: "Same")
        let work = detail(20, names: [b, a])
        let routes = WorkDetailRouteScrollOffsetStore()
        let route = LibraryRoute.workDetail(20)
        let visit = try #require(routes.topicVisit(for: route))
        visit.pageSize = 20
        visit.layout = .cover
        #expect(visit.creatorSelection(in: work, kind: .artist) == .tag(a.id))
        let firstTag = try #require(work.creatorSections(for: .artist).first?.searchTag)
        #expect(SearchQueryTextEditor.tokenText(for: firstTag, state: .selected) == #"a:"one name"$"#)
        visit.selectCreator(in: work, kind: .artist, selection: .tag(b.id))
        let location = try #require(visit.location)
        let slots = try #require(location.slots(work: work, character: nil))
        #expect(Pagination.pageItems(slots, page: 2, pageSize: visit.pageSize).first?.book.id == book.id)
        visit.pageByLocation[location] = 2
        visit.reading.positions[location] = .init(depth: 300, anchor: .book(book.id), layout: .cover,
                                                  pageSize: visit.pageSize, page: 2, width: 720)
        visit.selectCreator(in: work, kind: .group, selection: .untagged)
        #expect(visit.pageByLocation[try #require(visit.location)] == nil)
        #expect(visit.creatorSelection(in: detail(21, names: [a, b]), kind: .artist) == .tag(a.id))
        visit.selectCreator(in: work, kind: .artist, selection: visit.creatorSelection(in: work, kind: .artist))
        let path = [route, LibraryRoute.bookDetail(book.id)]
        routes.pruneAfterPathChange(oldPath: [route], newPath: path)
        routes.pruneAfterPathChange(oldPath: path, newPath: [route])
        let restored = try #require(routes.topicVisit(for: route))
        #expect(restored.location == location)
        #expect(restored.pageByLocation[location] == 2)
        #expect(restored.reading.positions[location]?.anchor == .book(book.id))
        #expect(restored.creatorSelection(in: detail(20, names: [a]), kind: .artist) == .tag(a.id))
        #expect(restored.creatorSelection(in: detail(20, names: []), kind: .artist) == .untagged)
        var empty = work
        empty.sections = []
        #expect(restored.creatorSelection(in: empty, kind: .artist) == nil)
    }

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
        let visit = try #require(current)
        let layout = Bindable(visit).layout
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
