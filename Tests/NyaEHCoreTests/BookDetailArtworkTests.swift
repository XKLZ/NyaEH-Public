import Foundation
import Testing
@testable import NyaEHCore

@MainActor
struct BookDetailArtworkTests {
    private func tag(_ id: Int64, work: Bool = false, image: String? = nil, background: String? = nil,
                     revision: Int64 = 1) -> TagDisplaySummary {
        let namespace = work ? "parody" : "character"
        return TagDisplaySummary(id: id, namespace: namespace, name: "tag", rawValue: "\(namespace):tag",
                                 displayName: "Tag \(id)", count: 1,
                                 visualProfile: .init(tagID: id, foregroundAssetPath: image,
                                                      backgroundAssetPath: background, updatedAt: revision))
    }

    @Test func onePortraitKeepsTheWholeCastInTheRail() {
        let people = [tag(2), tag(3, image: "a"), tag(4, image: "b"), tag(5), tag(6), tag(7)]
            .map { BookDetailArtworkSnapshot.Character(tag: $0, claim: nil) }
        for work in [nil, tag(1, work: true), tag(1, work: true, image: "logo")] {
            let display = DetailArtworkLayout(work: work, characters: people, failures: [])
            #expect(display.format == .portraits)
            #expect(display.portraitIDs == [3, 4])
            let partial = DetailArtworkLayout(work: work, characters: people, failures: [people[1].tag.foregroundIdentity])
            #expect(partial.portraitIDs == [4])
            #expect(partial.format == .portraits)
            let grid = DetailArtworkPaging(ids: people.map(\.id), width: 450)
            #expect(Array(grid.ids[grid.last...]) == [5, 6, 7])
            #expect(partial.portraitIDs.isDisjoint(with: grid.ids[grid.last...]))
            let missing = DetailArtworkLayout(work: work, characters: people,
                                              failures: Set(people.map(\.tag.foregroundIdentity)))
            #expect(missing.format == .names)
        }
    }

    @Test func failureIsScopedToExactAssetRevision() {
        let work = tag(1, work: true, image: "logo", background: "sky")
        let actor = tag(2, image: "portrait")
        let failed = Set([actor.foregroundIdentity, work.foregroundIdentity])
        func layout(_ person: TagDisplaySummary) -> DetailArtworkLayout {
            DetailArtworkLayout(work: work, characters: [.init(tag: person, claim: nil)], failures: failed)
        }
        #expect(layout(actor).format == .names)
        #expect(!layout(actor).hasLogo)
        #expect(layout(tag(2, image: "portrait", revision: 2)).format == .portraits)
        #expect(layout(tag(2, image: "replacement")).format == .portraits)
        let newWork = tag(1, work: true, image: "logo", revision: 2)
        #expect(DetailArtworkLayout(work: newWork, characters: [], failures: failed).hasLogo)
        let backgroundOnly = tag(1, work: true, background: "sky")
        let solo = DetailArtworkLayout(work: backgroundOnly, characters: [], failures: [])
        #expect(solo.format == .workOnly)
        #expect(!solo.hasLogo)
    }

    @Test func layoutKeepsBothColumnsAtEveryWidth() {
        for width: CGFloat in [320, 559, 560, 561, 750, 1240] {
            for logo in [true, false] {
                func size(_ format: DetailArtworkLayout.Format, intro: Bool = true) -> DetailArtworkMetrics {
                    DetailArtworkMetrics(width: width, format: format, hasLogo: logo, hasIntro: intro)
                }
                for layout in [size(.portraits), size(.names), size(.workOnly)] {
                    #expect(layout.brandWidth + layout.castWidth == width)
                    #expect(layout.brandWidth >= 100 && layout.castWidth > layout.brandWidth)
                    #expect(layout.brandWidth == size(.portraits).brandWidth)
                }
                #expect(size(.portraits).height > size(.names).height)
                #expect(size(.workOnly).height > size(.workOnly, intro: false).height)
            }
        }
    }

    @Test func movingBetweenPeopleAndScrollingCancelDelayedIntroductions() {
        var focus = DetailArtworkSpotlight()
        focus.hover(1, inside: true)
        focus.hover(2, inside: true)
        focus.hover(1, inside: false)
        focus.reveal(1)
        #expect(focus.active == 2)
        #expect(focus.introduction == nil)
        focus.reveal(2)
        #expect(focus.introduction == 2)
        focus.hover(3, inside: true)
        #expect(focus.introduction == nil)
        focus.setScrolling(true)
        focus.hover(4, inside: true)
        focus.reveal(3)
        #expect(focus.active == nil && focus.introduction == nil)
        focus.setScrolling(false)
        focus.hover(4, inside: true)
        focus.hover(4, inside: false)
        focus.reveal(4)
        #expect(focus.active == nil && focus.introduction == nil)
    }

    @Test func bothDirectionsRequireAnIntroductionAndTheCurrentTarget() {
        var work = tag(1, work: true)
        var person = tag(2)
        work.visualProfile?.customIntro = " Work "
        person.translationIntro = "  "
        var spotlight = DetailArtworkSpotlight()
        spotlight.hover(work.id, inside: true)
        #expect(spotlight.preview(for: work) == nil)
        spotlight.reveal(work.id)
        #expect(spotlight.preview(for: work)?.effectiveIntro == "Work")
        spotlight.hover(person.id, inside: true)
        spotlight.reveal(work.id)
        #expect(spotlight.preview(for: work) == nil)
        spotlight.reveal(person.id)
        #expect(spotlight.preview(for: person) == nil)
        person.translationIntro = "Person"
        #expect(spotlight.preview(for: person)?.id == person.id)
        spotlight.setScrolling(true)
        #expect(spotlight.preview(for: person) == nil)
        spotlight.setScrolling(false)
        work.visualProfile?.customIntro = nil
        spotlight.hover(work.id, inside: true)
        spotlight.reveal(work.id)
        #expect(spotlight.preview(for: work) == nil)
    }

    @Test func followingPreservesTheImageAndCustomIntro() {
        var person = tag(2, image: "portrait")
        let key = person.foregroundIdentity
        person.translationIntro = "Translation"
        person.visualProfile?.customIntro = "  Artist notes "
        person.isFollowed = true
        #expect(person.foregroundIdentity == key)
        #expect(person.effectiveIntro == "Artist notes")
        person.visualProfile?.customIntro = " "
        #expect(person.effectiveIntro == "Translation")
        person.translationIntro = nil
        #expect(person.effectiveIntro == nil)
        #expect(TagHoverExplanationDelay.defaultMilliseconds == 600)
    }

    @Test func arrowsCoverAllCharactersAndReverseFromPartialGroup() {
        let ids = (1...8).map(Int64.init)
        let grid = DetailArtworkPaging(ids: ids, width: 500)
        #expect(grid.capacity == 3)
        #expect(grid.target(from: 0, forward: true) == 3)
        #expect(grid.target(from: 3, forward: true) == 5)
        #expect(grid.target(from: 5, forward: true) == 5)
        #expect(grid.target(from: 5, forward: false) == 3)
        #expect(grid.target(from: 3, forward: false) == 0)
        #expect(grid.target(from: 0, forward: false) == 0)
        #expect(grid.first(at: grid.column * 2.6) == 3)
        #expect(grid.first(at: -20) == 0)
        #expect(grid.first(at: grid.column * 7) == 5)
        for n in 1...16 {
            let tags = (1...n).map(Int64.init)
            for width: CGFloat in [180, 300, 511, 512, 622, 800, 1024] {
                let pages = DetailArtworkPaging(ids: tags, width: width)
                #expect(abs(pages.column * CGFloat(pages.capacity) - pages.viewport) < 0.001)
                #expect((pages.last == 0) == (CGFloat(n * 128) <= width))
                var start = 0
                var found = Set<Int64>()
                repeat {
                    found.formUnion(tags[start..<(start + pages.capacity)])
                    let next = pages.target(from: start, forward: true)
                    if next == start { break }
                    start = next
                } while start < n
                #expect(found == Set(tags))
            }
        }
    }
}
