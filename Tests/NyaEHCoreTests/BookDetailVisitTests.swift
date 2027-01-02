import Foundation
import Testing
@testable import NyaEHCore

@MainActor
struct BookDetailVisitTests {
    @Test func heroTitlePointerReachesBothEndsWithoutMovingShortText() {
        typealias Pan = BookDetailTitlePan
        #expect(Pan.fraction(x: 0, width: 0) == 0)
        for width: CGFloat in [237, 410, 828] {
            #expect(Pan.fraction(x: 4, width: width) == 0)
            #expect(Pan.fraction(x: width - 4, width: width) == 1)
            let middle = Pan.fraction(x: width / 2, width: width)
            #expect(middle == 0.5)
            #expect(Pan.offset(textWidth: width - 8, width: width, fraction: middle) == 0)
            #expect(Pan.offset(textWidth: width + 100, width: width, fraction: middle) == -50)
            #expect(Pan.offset(textWidth: width + 260, width: width, fraction: middle) == -130)
            #expect(Pan.offset(textWidth: width + 260, width: width, fraction: 1) == -260)
        }
    }

    @Test func selectorsNeverReserveASecondColumnOrChangeHeight() {
        typealias Hero = BookDetailHeroMotionMetrics
        for width: CGFloat in [510, 820, 963.5, 964, 964.5, 968, 969, 990, 1160, 1240, 1800] {
            for progress: CGFloat in [0, 0.22, 0.33, 0.56, 1] {
                let reference = Hero.layout(containerWidth: width, progress: progress)
                for series in [true, false] {
                    for editions in [true, false] {
                        let layout = Hero.layout(containerWidth: width, progress: progress,
                                                 hasEditions: editions, hasSeries: series)
                        #expect(layout.coverFrame == reference.coverFrame)
                        #expect(layout.cardFrame == reference.cardFrame)
                        #expect(layout.titleFrame == reference.titleFrame)
                        #expect(layout.showsSeriesEntry == (series && !layout.isCompact))
                        #expect(layout.showsVersionPicker == (editions && !layout.isCompact))
                    }
                }
            }
        }
    }

    @Test func seriesDirectoryFollowsLogicalSlotsAndScopesRatherThanEditionIDs() {
        let visit = BookDetailVisit()
        let scope = BookDetailVisit.SeriesScope(collectionID: 11, hidden: false)
        let memory = visit.seriesPosition(for: scope)
        #expect(memory.start(current: 2, count: 12) == 1)
        var selection = HeroSeriesSelection()
        selection.open("3", firstRow: memory.start(current: 2, count: 12))
        memory.firstRow = 0
        #expect(selection.openingRow == 1)
        memory.firstRow = 7
        #expect(memory.start(current: 9, count: 12) == 7)
        #expect(memory.start(current: 2, count: 12) == 1)
        #expect(memory.start(current: 11, count: 12) == 8)
        #expect(memory.start(current: 0, count: 12) == 0)
        #expect(visit.seriesPosition(for: scope) === memory)
        #expect(visit.seriesPosition(for: .init(collectionID: 11, hidden: true)).firstRow == nil)
        #expect(visit.seriesPosition(for: .init(collectionID: 12, hidden: false)).firstRow == nil)
    }

    @Test func seriesViewportIsAlwaysWholeRowsAndClampsToBothEnds() {
        for count in [1, 3, 4, 5, 12] {
            for height: CGFloat in [267, 312, 435, 491] {
                let grid = SeriesDirectoryGrid(height: height, count: count)
                #expect(grid.viewport == CGFloat(min(4, count)) * grid.stride)
                #expect(grid.top(at: -34) == 0)
                #expect(grid.top(at: 9999) == max(count - 4, 0))
                #expect(grid.top(at: grid.stride * 0.52) == (count > 4 ? 1 : 0))
                #expect(grid.viewport + 2 * grid.bar <= height)
            }
        }
    }

    @Test func shortWheelStrokesAdvanceOneRowAndClampAtBothEnds() {
        let grid = SeriesDirectoryGrid(height: 483, count: 12)
        #expect(grid.restingRow(at: 30, from: 0) == 1)
        #expect(grid.restingRow(at: grid.stride - 10, from: 1) == 0)
        #expect(grid.restingRow(at: grid.stride * 2.7, from: 0) == 3)
        #expect(grid.restingRow(at: -10, from: 0) == 0)
        #expect(grid.restingRow(at: grid.stride * 8 + 10, from: 8) == 8)
        #expect(grid.restingRow(at: grid.stride + 0.25, from: 1) == 1)
    }

    @Test func versionHoverIsTransientAndScopedToTheVisibleEdition() {
        let books = (1...3).map { n in
            LibraryBook(databaseID: Int64(n), title: "Book", hash: String(n), filepath: "test.cbz")
        }
        let (a, b, c) = (books[0], books[1], books[2])
        var preview = BookDetailVersionPreview()
        preview.hover(b.id, inside: true, current: a.id)
        #expect(preview.front(current: a, visible: books).id == b.id)
        preview.hover(c.id, inside: true, current: a.id)
        preview.hover(b.id, inside: false, current: a.id)
        #expect(preview.front(current: a, visible: books).id == c.id)
        #expect(preview.front(current: a, visible: [a, b]).id == a.id)
        #expect(preview.front(current: b, visible: books).id == b.id)
        preview.hover(c.id, inside: false, current: a.id)
        #expect(preview.front(current: a, visible: books).id == a.id)
        preview.hover(b.id, inside: true, current: a.id)
        preview.clear()
        #expect(preview.front(current: a, visible: books).id == a.id)
    }

    @Test func coverReturnsFromTheActualRowOrNearestEdge() {
        let grid = SeriesDirectoryGrid(height: 491, count: 12)
        #expect(grid.origin(for: 3, top: 1) == .row(2))
        #expect(grid.origin(for: 3, top: 1.5) == .row(1.5))
        #expect(grid.origin(for: 2, top: 8) == .above)
        #expect(grid.origin(for: 9, top: 0) == .below)
    }

    @Test func selectionConsumesOnlyOneClickOrCancellationPerOpening() {
        var selection = HeroSeriesSelection()
        selection.open("3")
        let old = selection.generation
        let unrelated = selection.finish(old, current: "4")
        let accepted = selection.finish(old, current: "3")
        let duplicate = selection.finish(old, current: "3")
        #expect(!unrelated && accepted && !duplicate)
        selection.open("3")
        let stale = selection.finish(old, current: "3")
        #expect(!stale && selection.isOpen)
        let latest = selection.finish(selection.generation, current: "3")
        #expect(latest)
        #expect(!selection.isOpen)
    }

    @Test func liveResizeSharesOneHeightWithTheScrollReservation() {
        typealias Hero = BookDetailHeroMotionMetrics
        // The old text measurement at 964 pt alternated between 419 and 419.5 pt.
        #expect(Hero.layout(containerWidth: 964, progress: 0).coverColumnHeight == 420)
        for width in stride(from: CGFloat(480), through: 1240, by: 0.5) {
            let layout = Hero.layout(containerWidth: width, progress: 0, hasEditions: true)
            let collapsed = Hero.layout(containerWidth: width, progress: 1)
            #expect(layout.cardFrame.height == Hero.expandedCardHeight(containerWidth: width))
            #expect(layout.coverColumnHeight.rounded(.up) == layout.coverColumnHeight)
            #expect(layout.titleSlotHeight == collapsed.titleSlotHeight)
            #expect(layout.titleSlotHeight >= 2.5 * layout.titleFontSize)
            #expect(collapsed.expandedTitleWidth == layout.expandedTitleWidth)
        }
    }

    @Test func controlBandsStaySymmetricWithOrWithoutEditions() {
        typealias Hero = BookDetailHeroMotionMetrics
        for width: CGFloat in [480, 510, 800, 1240, 2000] {
            let single = Hero.layout(containerWidth: width, progress: 0)
            let stacked = Hero.layout(containerWidth: width, progress: 0, hasEditions: true)
            #expect(stacked.coverFrame.width == single.coverFrame.width)
            #expect(stacked.coverFrame.minY - stacked.cardFrame.minY >= Hero.controlBand - 0.001)
            #expect(stacked.titleFrame.width >= 230)
            #expect(stacked.cardFrame == single.cardFrame)
            for step: CGFloat in [0, 0.25, 0.5, 0.75, 1] {
                let layout = Hero.layout(containerWidth: width, progress: step, hasEditions: true)
                #expect(layout.coverFrame == Hero.layout(containerWidth: width, progress: step).coverFrame)
                #expect(abs(layout.coverFrame.midY - layout.cardFrame.midY) < 0.001)
            }
            let collapsed = Hero.layout(containerWidth: width, progress: 1, hasEditions: true)
            #expect(collapsed.coverFrame == Hero.layout(containerWidth: width, progress: 1).coverFrame)
            #expect(collapsed.compactOpacity == 1)
            #expect(collapsed.secondaryOpacity == 0)
        }
    }

    @Test func titleMovesContinuouslyWithoutOverlappingTheTwoSetsOfControls() {
        typealias Hero = BookDetailHeroMotionMetrics
        var prior = Hero.layout(containerWidth: 510, progress: 0, hasEditions: true)
        for step in 1...100 {
            let next = Hero.layout(containerWidth: 510, progress: CGFloat(step) / 100,
                                   hasEditions: true)
            #expect(next.expandedTitleWidth == prior.expandedTitleWidth)
            #expect(next.coverColumnHeight == prior.coverColumnHeight)
            #expect(next.cardFrame.height <= prior.cardFrame.height)
            #expect(next.compactOpacity >= prior.compactOpacity)
            #expect(next.compactOpacity - prior.compactOpacity < 0.06)
            #expect(abs(next.compactOpacity + next.secondaryOpacity - 1) < 0.001)
            #expect(next.compactControlsOpacity * next.expandedControlsOpacity == 0)
            #expect(next.compactControlsOpacity >= prior.compactControlsOpacity)
            #expect(next.expandedControlsOpacity <= prior.expandedControlsOpacity)
            #expect(next.coverFrame.minY >= next.cardFrame.minY)
            prior = next
        }
    }

    @Test func heroProgressIsVisibleOnlyDuringReadingAndKeepsTheBookmark() throws {
        let book = LibraryBook(title: "Hero", hash: "sample", filepath: "sample.cbz")
        for language: AppLanguage in [.zhHans, .zhHant, .ja, .ko, .en] {
            let localizer = AppLocalizer(language: language)
            var state = BookReadingState(bookID: 1, currentPageIndex: 31, totalPages: 52, updatedAt: 1)
            let labels = try #require(BookDetailReadingStatus(book: book, state: state).progressLabels(localizer))
            #expect(labels.position == localizer.pageIndicator(current: 32, total: 52))
            #expect(labels.percentage == (32.0 / 52).formatted(.percent.precision(.fractionLength(0))))
            state.completedAt = 2
            let completed = BookDetailReadingStatus(book: book, state: state)
            #expect(completed.progressLabels(localizer) == nil)
            #expect(completed.state?.currentPageIndex == 31)
            #expect(completed.primaryTitle == .detailReadAgain)
            #expect(completed.description(localizer, compact: true) == localizer.string(.readerCompleted))
            state.completedAt = nil
            state.totalPages = 0
            let unknown = try #require(BookDetailReadingStatus(book: book, state: state).progressLabels(localizer))
            #expect(unknown.position == String(format: localizer.string(.detailReadTo), 32))
            #expect(unknown.percentage == nil)
            state.currentPageIndex = 0
            #expect(BookDetailReadingStatus(book: book, state: state).progressLabels(localizer) == nil)
            #expect(BookDetailReadingStatus(book: book, state: nil).progressLabels(localizer) == nil)
            let count = BookDetailReadCount.hint(count: 3, lastReadAt: nil, localizer: localizer)
            #expect(count == String(format: localizer.string(.cardTimesRead), "3"))
            #expect(BookDetailReadCount.hint(count: 3, lastReadAt: 1, localizer: localizer).hasPrefix(count + " · "))
        }
    }

    @Test func heroAttributesUseExplicitFlagsAndRecognizedCensorshipOnly() {
        var book = LibraryBook(title: "Hero", hash: "sample", filepath: "sample.cbz")
        for language: AppLanguage in [.zhHans, .zhHant, .ja, .ko, .en] {
            let localizer = AppLocalizer(language: language)
            for record in ["unknown", "unrecognized", "uncensored", "mosaic censorship", "full censored"] {
                book.censorship = record
                book.isTranslated = record == "uncensored"
                book.isFullColor = record == "full censored"
                book.hasExtraneousAds = record == "mosaic censorship"
                let known = ["uncensored", "mosaic censorship", "full censored"].contains(record)
                let icons = BookDetailHeroAttribute.attributes(for: book, metadata: BookCardMetadata(book: book),
                                                               localizer: localizer)
                #expect(icons.map(\.id) == [.statusTranslatedShort, .fullColor, .statusCensorshipShort, .statusAdsShort])
                #expect(icons.map(\.active) == [book.isTranslated, book.isFullColor, known, book.hasExtraneousAds])
                #expect(icons[2].symbol == (known && record != "uncensored" ? "eye.slash" : "eye"))
                #expect(icons[2].description.hasSuffix(localizer.versionCensorshipDescription(known ? record : "unknown")))
                #expect(icons[0].description.contains(localizer.string(.detailUnmarkedAttribute)) == !book.isTranslated)
            }
        }
    }

    @Test func revisitingSourceTopicFromBookKeepsBothVisits() throws {
        let routes = WorkDetailRouteScrollOffsetStore()
        let path: [LibraryRoute] = [.characterDetail(1), .bookDetail("2"), .characterDetail(1)]
        let first = try #require(routes.topicVisit(in: path, at: 0))
        let second = try #require(routes.topicVisit(in: path, at: 2))
        first.location = .character(1, .work(3))
        second.preferredWorkID = 4
        #expect(first !== second)
        #expect(Set(routes.layers(for: path).map(\.id)).count == 3)
        routes.pruneAfterPathChange(oldPath: path, newPath: Array(path.dropLast()))
        #expect(routes.topicVisit(in: path, at: 0)?.location == .character(1, .work(3)))
        #expect(routes.topicVisit(in: path, at: 2)?.preferredWorkID == nil)
    }

    @Test func replacementKeepsOneVisitUntilPop() {
        let routes = WorkDetailRouteScrollOffsetStore()
        let origin: [LibraryRoute] = [.workDetail(42), .characterDetail(36)]
        var path = origin + [.bookDetail("1")]
        let visit = routes.bookVisit(in: path, at: 2)
        visit.verticalOffset = 532
        visit.characters(for: 42).remember(1, in: [61, 72])
        let layers = routes.layers(for: path).map(\.id)
        for id in ["2", "3", "3", "1"] {
            let next = LibraryNavigationPathReducer.pathAfterOpeningBook(id, source: .bookDetail, currentPath: path)
            routes.pruneAfterPathChange(oldPath: path, newPath: next)
            #expect(next == origin + [.bookDetail(id)])
            #expect(routes.layers(for: next).map(\.id) == layers)
            #expect(routes.bookVisit(in: next, at: 2) === visit)
            #expect(LibraryNavigationPathReducer.pathAfterGoingBack(from: next) == origin)
            path = next
        }
        let nested = path + [.relationships, .bookDetail("1")]
        #expect(routes.bookVisit(in: nested, at: 4) !== visit)
        #expect(Set(routes.layers(for: nested).map(\.id)).count == nested.count)
        routes.pruneAfterPathChange(oldPath: nested, newPath: path)
        #expect(routes.bookVisit(in: path, at: 2).verticalOffset == 532)
        #expect(routes.bookVisit(in: path, at: 2).characters(for: 42).firstID == 72)
        routes.pruneAfterPathChange(oldPath: path, newPath: origin)
        #expect(routes.bookVisit(in: path, at: 2) !== visit)
        #expect(LibraryNavigationPathReducer.pathAfterOpeningBook("3", source: .bookDetail, currentPath: origin) == origin)
    }

    @Test func ungroupedOriginAndRootReset() {
        let routes = WorkDetailRouteScrollOffsetStore()
        let path: [LibraryRoute] = [.bookDetail("1")]
        let id = routes.layers(for: path).first?.id
        let replacement = LibraryNavigationPathReducer.pathAfterOpeningBook("2", source: .bookDetail, currentPath: path)
        #expect(replacement == [.bookDetail("2")])
        #expect(routes.layers(for: replacement).first?.id == id)
        routes.clearAfterBaseDestinationChange()
        #expect(routes.layers(for: replacement).first?.id != id)
    }

    @Test func artworkPositionsSurviveReturnsButNeverCrossEditions() {
        let visit = BookDetailVisit()
        var book = LibraryBook(databaseID: 1, title: "Work", hash: "A", filepath: "/offline/a.cbz")
        visit.display(book)
        visit.artwork.reconcile([10, 20, 30])
        #expect(visit.artwork.selectedID == 10)
        visit.artwork.selectedID = 20
        visit.artwork.expanded = true
        visit.characters(for: 20).remember(2, in: [1, 2, 3, 4])
        visit.characters(for: nil).remember(1, in: [5, 6])
        visit.display(book)
        visit.artwork.reconcile([30, 20])
        #expect(visit.artwork.selectedID == 20 && visit.artwork.expanded)
        #expect(visit.characters(for: 20).firstID == 3)
        #expect(visit.characters(for: 30).firstID == nil)
        #expect(visit.characters(for: nil).firstID == 6)
        visit.artwork.expanded = false
        visit.artwork.reconcile([10, 30])
        #expect(visit.artwork.selectedID == 10)
        visit.artwork.expanded = true
        book.databaseID = 2
        visit.display(book)
        #expect(visit.artwork.selectedID == nil && !visit.artwork.expanded)
        #expect(visit.characters(for: 20).firstID == nil)
        #expect(visit.characters(for: nil).firstID == nil)
    }

    @Test func railRestoresByTagThenByNearestColumn() {
        let rail = BookDetailRailMemory()
        rail.remember(3, in: [10, 11, 12, 13, 14, 15])
        #expect(rail.first(in: [9, 10, 11, 12, 13, 14, 15], capacity: 3) == 4)
        #expect(rail.first(in: [11, 12, 13, 14], capacity: 3) == 1)
        #expect(rail.first(in: [10, 11, 12, 14, 15], capacity: 2) == 3)
        #expect(rail.first(in: [10, 11, 12, 14, 15], capacity: 5) == 0)
        #expect(rail.first(in: [], capacity: 2) == 0)
    }
}
