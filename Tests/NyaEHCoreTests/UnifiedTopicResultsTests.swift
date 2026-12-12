import Testing
import SwiftUI
@testable import NyaEHCore

struct UnifiedTopicResultsTests {
    @Test("Expanded work choices initially align the current row with its plaque in short and clipped columns")
    func expandedWorkChoices() {
        let viewport = CGSize(width: 405, height: 420)
        for (y, index, count) in [(160, 1, 3), (165, 5, 13), (0, 0, 13), (0, 12, 13), (344, 0, 13), (344, 12, 13)] {
            let anchor = CGRect(x: 180, y: y, width: 210, height: 76)
            let layout = CreatorWorkListLayout(anchor: anchor, viewport: viewport, index: index, count: count)
            let stride = anchor.height + CreatorWorkListLayout.gap
            let overflow = CGFloat(count) * stride - CreatorWorkListLayout.gap - layout.frame.height
            let row = layout.reversed ? count - 1 - index : index
            let rowY = layout.frame.minY + CGFloat(row) * stride - layout.initialScrollFraction * overflow
            #expect(abs(rowY - anchor.minY) < 0.001)
            #expect(layout.frame.width == anchor.width && layout.frame.minX == anchor.minX)
            #expect(layout.frame.height >= 2 * stride - CreatorWorkListLayout.gap)
            #expect(layout.frame.minY >= 0 && layout.frame.maxY <= viewport.height)
        }
    }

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

    @Test("Each topic's first item names its subject and shares its symbol with the corresponding filter")
    func topicNavigationLabels() {
        let work = UnifiedTopicEntry.work(1)
        let artist = UnifiedTopicEntry.creator(.artist, 2)
        let group = UnifiedTopicEntry.creator(.group, 3)
        let character = UnifiedTopicEntry.character(4)
        let localizer = AppLocalizer(language: .zhHans)
        func titles(_ entry: UnifiedTopicEntry) -> [String] {
            entry.pages.map { localizer.string(entry.navigationItem(for: $0).title) }
        }
        #expect(titles(work) == ["作品", "角色", "作者", "社团"])
        #expect(titles(character) == titles(work))
        #expect(titles(artist) == ["作者", "作品", "角色"])
        #expect(titles(group) == ["社团", "作品", "角色"])
        #expect(artist.navigationItem(for: .overview).symbol == work.navigationItem(for: .artist).symbol)
        #expect(group.navigationItem(for: .overview).symbol == work.navigationItem(for: .group).symbol)
        #expect(work.navigationItem(for: .overview).symbol == group.navigationItem(for: .work).symbol)
        #expect(artist.pages.first == .overview && group.pages.first == .overview && work.pages.first == .overview)
    }

    @MainActor
    @Test("Creator links push a complete topic and preserve the source visit through a book and reciprocal links")
    func creatorTopicReturn() throws {
        let routes = WorkDetailRouteScrollOffsetStore()
        let route = LibraryRoute.creatorDetail(.artist, 5)
        let source = LibraryRoute.workDetail(3)
        let visit = try #require(routes.topicVisit(for: route))
        let artist = TagDisplaySummary(id: 5, namespace: "artist", name: "pen", rawValue: "artist:pen",
                                      displayName: "Pen", count: 1)
        let group = TagDisplaySummary(id: 6, namespace: "group", name: "ink", rawValue: "group:ink",
                                     displayName: "Ink", count: 2)
        let book = LibraryBook(databaseID: 80, title: "Unsigned", hash: "ink", filepath: "/fixture/ink")
        let slot = WorkTopicBookSlot(id: .init(book), book: book, claim: nil)
        let evidence = CreatorRelation.Evidence(inferred: true, editions: [81])
        let work = CreatorTopicSection(tag: nil, slots: [])
        let artistDetail = CreatorTopicDetail(subject: artist, overview: [], works: [work], characters: [],
                                              counterparts: [.init(tag: group, evidence: evidence)])
        visit.applyCreator(artistDetail)
        visit.selectProfilePage(.work, in: artistDetail)
        let location = try #require(visit.location)
        #expect(location == .profile(artist.id, .init(page: .work, selection: .untagged)))
        visit.layout = .cover
        visit.expansion = 0.75
        visit.pageByLocation[location] = 2
        visit.reading.positions[location] = .init(depth: 120, anchor: .book("signed"), layout: .cover,
                                                   pageSize: 20, page: 2, width: 800)
        let path = LibraryNavigationPathReducer.pathAfterOpeningTopic(route, currentPath: [source])
        let target = LibraryRoute.creatorDetail(.group, group.id)
        let linked = LibraryNavigationPathReducer.pathAfterOpeningTopic(target, currentPath: path)
        #expect(linked == [source, route, target])
        #expect(LibraryNavigationPathReducer.pathAfterOpeningTopic(route, currentPath: linked) == path)
        let groupVisit = try #require(routes.topicVisit(for: target))
        let groupDetail = CreatorTopicDetail(subject: group, overview: [slot], works: [], characters: [],
                                             counterparts: [.init(tag: artist, evidence: evidence)])
        groupVisit.applyCreator(groupDetail)
        #expect(groupVisit.location == .profile(group.id, .init()))
        #expect(groupVisit.location?.slots(work: nil, character: nil, creator: groupDetail) == [slot])
        let covering = LibraryNavigationPathReducer.pathAfterOpeningBook(book.id, source: groupVisit.bookOpenSource,
                                                                         currentPath: linked)
        #expect(covering == linked + [.bookDetail(book.id)])
        routes.pruneAfterPathChange(oldPath: covering, newPath: linked)
        #expect(routes.topicVisit(for: target) === groupVisit)
        routes.pruneAfterPathChange(oldPath: linked, newPath: path)
        let restored = try #require(routes.topicVisit(for: route))
        restored.applyCreator(artistDetail)
        #expect(restored.location == location && restored.layout == .cover && restored.expansion == 0.75)
        #expect(restored.pageByLocation[location] == 2 && restored.reading.positions[location]?.anchor == .book("signed"))
        restored.selectProfilePage(.overview, in: artistDetail)
        restored.selectProfilePage(.work, in: artistDetail)
        #expect(restored.location == location)
    }

    @MainActor
    @Test("Only multiple counterparts have a home row and evidence changes never filter the subject")
    func creatorLinksFollowEvidence() throws {
        func tag(_ id: Int64, _ namespace: String) -> TagDisplaySummary {
            .init(id: id, namespace: namespace, name: "t", rawValue: "\(namespace):t", displayName: "T", count: 1)
        }
        let book = LibraryBook(databaseID: 7, title: "Book", hash: "g", filepath: "/fixture/group")
        let slot = WorkTopicBookSlot(id: .init(book), book: book, claim: nil)
        for kind in WorkCreatorKind.allCases {
            let subject = tag(1, kind.rawValue)
            let opposite: WorkCreatorKind = kind == .artist ? .group : .artist
            let visit = UnifiedTopicVisit(entry: .creator(kind, subject.id))
            for count in [0, 1, 2, 4, 1, 0] {
                let peers = (0..<count).map { index in
                    CreatorCounterpart(tag: tag(Int64(index + 2), opposite.rawValue),
                                       evidence: .init(inferred: false, editions: [7]))
                }
                let detail = CreatorTopicDetail(subject: subject, overview: [slot], works: [], characters: [],
                                                counterparts: peers)
                visit.applyCreator(detail)
                let home = try #require(visit.location)
                #expect(home == .profile(subject.id, .init()))
                #expect(detail.counterpartKind == opposite)
                #expect(detail.showsCounterpartRow(at: home) == (count > 1))
                #expect(home.slots(work: nil, character: nil, creator: detail) == [slot])
                for page in [UnifiedTopicSubpage.work, .character] {
                    #expect(!detail.showsCounterpartRow(at: .profile(subject.id, .init(page: page))))
                }
                visit.selectProfilePage(kind == .artist ? .group : .artist, in: detail)
                #expect(visit.location == home)
                if count == 4 { visit.leadingCounterpartID = peers.last?.id }
                if count < 2 { #expect(visit.leadingCounterpartID == nil) }
            }
        }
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
