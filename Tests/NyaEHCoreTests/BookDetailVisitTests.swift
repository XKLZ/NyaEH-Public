import Foundation
import Testing
@testable import NyaEHCore

@MainActor
struct BookDetailVisitTests {
    @Test func seriesColumnUsesOnlyExpandedWidthAndDoesNotAffectCollapsedHero() throws {
        typealias Hero = BookDetailHeroMotionMetrics
        for width: CGFloat in [510, 820, 963.5, 964, 964.5, 968, 969, 990, 1160, 1240, 1800] {
            let regular = Hero.layout(containerWidth: width, progress: 0, hasEditions: true)
            let expanded = Hero.layout(containerWidth: width, progress: 0, hasEditions: true, hasSeries: true)
            #expect(regular.seriesWidth == nil)
            #expect(regular.coverFrame == expanded.coverFrame)
            #expect(regular.cardFrame == expanded.cardFrame)
            if width <= 964.5 {
                #expect(expanded.seriesWidth == nil)
                #expect(expanded.titleFrame == regular.titleFrame)
            } else if width >= 990 {
                let column = try #require(expanded.seriesWidth)
                #expect((220...268).contains(column))
                #expect(expanded.expandedTitleWidth >= Hero.minimumInformationWidth)
                #expect(abs(expanded.titleFrame.maxX + Hero.seriesGap + column - regular.titleFrame.maxX) < 0.001)
            }
            for progress: CGFloat in [0, 0.22, 0.33, 0.56, 1] {
                let tall = Hero.layout(containerWidth: width, progress: progress,
                                       expandedTitleColumnHeight: 650, hasSeries: true)
                #expect(tall.seriesWidth == expanded.seriesWidth)
                #expect(tall.expandedTitleWidth == expanded.expandedTitleWidth)
                if progress == 1 {
                    #expect(tall.expandedControlsOpacity == 0)
                    #expect(tall.titleFrame == Hero.layout(containerWidth: width, progress: 1).titleFrame)
                }
            }
        }
    }

    @Test func seriesDirectoryFollowsLogicalSlotsAndScopesRatherThanEditionIDs() {
        let visit = BookDetailVisit()
        let scope = BookDetailVisit.SeriesScope(collectionID: 11, hidden: false)
        let memory = visit.seriesPosition(for: scope)
        memory.prepare(group: scope.collectionID)
        func reveal(_ index: Int, viewport: CGFloat = 312) -> CGFloat {
            memory.target(index: index, itemLength: 82, spacing: 6, inset: 2,
                          viewport: viewport, limit: 1054 - viewport)
        }
        #expect(reveal(2) == 0)
        memory.offset = 650
        #expect(reveal(2) == 650)
        #expect(reveal(9) == 650)
        #expect(reveal(11) == 742)
        #expect(reveal(11, viewport: 360) == 694)
        #expect(reveal(2) == 176)
        #expect(visit.seriesPosition(for: scope) === memory)
        #expect(visit.seriesPosition(for: .init(collectionID: 11, hidden: true)).offset == 0)
        #expect(visit.seriesPosition(for: .init(collectionID: 12, hidden: false)).offset == 0)
    }

    @Test func liveResizeDoesNotFeedRoundedCoverMeasurementsBackIntoTheHero() {
        typealias Hero = BookDetailHeroMotionMetrics
        // At a 1164 pt window width with a 200 pt sidebar, the old minimum
        // was 419.469... pt. The centered view reported 419 and 419.5 in turn.
        var height: CGFloat = 422
        for measured: CGFloat in [419, 419.5, 419, 419.5, 420] {
            let layout = Hero.layout(containerWidth: 964, progress: 0,
                                     expandedTitleColumnHeight: height, hasEditions: true)
            #expect(layout.coverColumnHeight == 420)
            height = Hero.titleHeightOverride(measured, minimum: layout.coverColumnHeight)
            #expect(height == 0)
            #expect(Hero.expandedCardHeight(titleColumnHeight: height, containerWidth: 964, hasEditions: true)
                    == 420 + Hero.heroInnerPadding * 2)
        }
    }

    @Test func liveResizeReleasesTheLongTitleHeightWhenItFitsAgain() {
        typealias Hero = BookDetailHeroMotionMetrics
        for hasEditions in [false, true] {
            var height: CGFloat = 0
            for width: CGFloat in [1080, 964, 726, 656, 510, 656, 726, 964, 1080] {
                let layout = Hero.layout(containerWidth: width, progress: 0.35,
                                         expandedTitleColumnHeight: height, hasEditions: hasEditions)
                let minimum = layout.coverColumnHeight
                #expect(minimum.rounded(.up) == minimum)
                let textHeight: CGFloat = width < 726 ? 535.5 : 260
                height = Hero.titleHeightOverride(max(minimum, textHeight), minimum: minimum)
                #expect(height == (width < 726 ? 536 : 0))
                let updated = Hero.layout(containerWidth: width, progress: 1,
                                          expandedTitleColumnHeight: height, hasEditions: hasEditions)
                #expect(updated.expandedTitleHeight == max(minimum, height))
                #expect(updated.coverColumnHeight == minimum)
                #expect(updated.expandedTitleWidth == layout.expandedTitleWidth)
            }
        }
    }

    @Test func versionPickerReservesSpaceOnlyInTheExpandedCoverColumn() {
        typealias Hero = BookDetailHeroMotionMetrics
        for width: CGFloat in [480, 510, 800, 1240, 2000] {
            let single = Hero.layout(containerWidth: width, progress: 0)
            let stacked = Hero.layout(containerWidth: width, progress: 0, hasEditions: true)
            #expect(stacked.coverFrame.width == single.coverFrame.width)
            #expect(stacked.coverFrame.maxY + Hero.pickerSpace <= stacked.cardFrame.maxY - Hero.heroInnerPadding + 0.001)
            #expect(stacked.titleFrame.width >= 230)
            #expect(stacked.cardFrame.height - single.cardFrame.height <= Hero.pickerSpace + 0.001)
            let collapsed = Hero.layout(containerWidth: width, progress: 1, hasEditions: true)
            #expect(collapsed.coverFrame == Hero.layout(containerWidth: width, progress: 1).coverFrame)
            #expect(collapsed.compactOpacity == 1)
            #expect(collapsed.secondaryOpacity == 0)
        }
    }

    @Test func titleMovesContinuouslyWithoutOverlappingTheTwoSetsOfControls() {
        typealias Hero = BookDetailHeroMotionMetrics
        var prior = Hero.layout(containerWidth: 510, progress: 0, expandedTitleColumnHeight: 650, hasEditions: true)
        for step in 1...100 {
            let next = Hero.layout(containerWidth: 510, progress: CGFloat(step) / 100,
                                   expandedTitleColumnHeight: 650, hasEditions: true)
            #expect(next.expandedTitleWidth == prior.expandedTitleWidth)
            #expect(next.expandedTitleHeight == 650)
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

    @Test func progressUsesTheEditionBookmarkEvenWhenManuallyCompleted() {
        let book = LibraryBook(title: "Hero", hash: "sample", filepath: "sample.cbz")
        var state = BookReadingState(bookID: 1, currentPageIndex: 31, totalPages: 52, updatedAt: 1)
        for language: AppLanguage in [.zhHans, .zhHant, .ja, .ko, .en] {
            let localizer = AppLocalizer(language: language)
            state.completedAt = nil
            let reading = BookDetailReadingStatus(book: book, state: state).progressLabels(localizer)
            #expect(reading.position == localizer.pageIndicator(current: 32, total: 52))
            #expect(reading.state == (32.0 / 52).formatted(.percent.precision(.fractionLength(0))))
            state.completedAt = 2
            let completed = BookDetailReadingStatus(book: book, state: state).progressLabels(localizer)
            #expect(completed.position == reading.position)
            #expect(completed.state == localizer.string(.readerCompleted))
        }
        let localizer = AppLocalizer(language: .zhHans)
        state.completedAt = nil
        state.totalPages = 0
        let unknown = BookDetailReadingStatus(book: book, state: state).progressLabels(localizer)
        #expect(unknown.position == "已读至第 32 页")
        #expect(unknown.state == nil)
        state.currentPageIndex = 0
        #expect(BookDetailReadingStatus(book: book, state: state).progressLabels(localizer).position
                == localizer.string(.cardUnread))
    }

    @Test func narrowHeroFitsTheActualCoverAndGrowsWithTheTitle() {
        let narrow = BookDetailHeroMotionMetrics.layout(containerWidth: 510, progress: 0, expandedTitleColumnHeight: 280)
        let tall = BookDetailHeroMotionMetrics.layout(containerWidth: 510, progress: 0, expandedTitleColumnHeight: 570)
        #expect(narrow.cardFrame.height < BookDetailHeroMotionMetrics.expandedCardHeight)
        #expect(narrow.titleFrame.height >= 280)
        #expect(tall.titleFrame.height >= 570)
        #expect(tall.coverFrame.size == narrow.coverFrame.size)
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
        visit.characters(for: 42).offset = 72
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
        #expect(routes.bookVisit(in: path, at: 2).characters(for: 42).offset == 72)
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

    @Test func railPreservesOffsetsUntilNewSelectionNeedsReveal() {
        let rail = BookDetailRailMemory()
        rail.prepare(group: 11)
        #expect(rail.target(index: 4, itemLength: 100, spacing: 10, inset: 2, viewport: 300, limit: 800) == 244)
        rail.offset = 334
        #expect(rail.target(index: 5, itemLength: 100, spacing: 10, inset: 2, viewport: 340, limit: 800) == 334)
        rail.offset = 500
        rail.prepare(group: 11)
        #expect(rail.target(index: 5, itemLength: 100, spacing: 10, inset: 2, viewport: 300, limit: 800) == 500)
        #expect(rail.target(index: 1, itemLength: 100, spacing: 10, inset: 2, viewport: 300, limit: 800) == 110)
        rail.prepare(group: 12)
        #expect(rail.offset == 0)
        #expect(rail.selection == nil)
    }
}
