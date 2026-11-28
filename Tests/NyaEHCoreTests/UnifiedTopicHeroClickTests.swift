import Foundation
import Testing
@testable import NyaEHCore

struct UnifiedTopicHeroClickTests {
    @Test("The header and a distant scroll offset move together and reverse from their current values")
    func deepClickAndReverse() {
        let open = UnifiedTopicHeroClick(y: 2_000, expansion: 0, travel: 220, reversing: nil, reduced: false)
        let middle = open.frame(at: 0.5)
        #expect(middle.y == 1_000)
        #expect(middle.expansion == 0.5)
        let reverse = UnifiedTopicHeroClick(y: middle.y, expansion: middle.expansion,
                                            travel: 220, reversing: open, reduced: false)
        #expect(reverse.frame(at: 0).y == middle.y)
        #expect(reverse.frame(at: 0).expansion == middle.expansion)
        #expect(reverse.frame(at: 1).y == 2_000)
        #expect(reverse.frame(at: 1).expansion == 0)
    }

    @Test("A nearby partial header continues from its current geometry and reduced motion skips distant books")
    func nearAndReducedClick() {
        let near = UnifiedTopicHeroClick(y: 150, expansion: 0.25, travel: 200, reversing: nil, reduced: false)
        #expect(near.frame(at: 0).expansion == 0.25)
        #expect(near.frame(at: 0.5).y == 75)
        #expect(near.frame(at: 0.5).expansion == 0.625)
        #expect(near.frame(at: 1).y == 0)
        #expect(near.frame(at: 1).expansion == 1)

        let reduced = UnifiedTopicHeroClick(y: 3_000, expansion: 0.25, travel: 200, reversing: nil, reduced: true)
        #expect(reduced.duration < near.duration)
        #expect(reduced.frame(at: 0).y == 150)
        #expect(reduced.frame(at: 1).y == 0)
        #expect(reduced.frame(at: 1).expansion == 1)
    }

    @Test("Settling uses the physical 32 pt bands, including the first part of the shelf")
    func snappingBands() {
        let travel: CGFloat = 220
        func endpoint(_ y: CGFloat, origin: CGFloat = 0) -> UnifiedTopicHeroEndpoint? {
            .nearby(y: y, travel: travel, origin: origin, expansion: 1 - min(travel, max(0, y - origin)) / travel)
        }
        #expect(endpoint(0) == nil)
        #expect(endpoint(32) == .expanded)
        #expect(endpoint(33) == nil)
        #expect(endpoint(187) == nil)
        #expect(endpoint(188) == .compact)
        #expect(endpoint(220) == nil)
        #expect(endpoint(252) == .compact)
        #expect(endpoint(253) == nil)
        #expect(endpoint(210, origin: 110) == nil)
        #expect(endpoint(1_008, origin: 1_000) == nil)
        #expect(endpoint(1_212, origin: 1_000) == nil)
        let snap = UnifiedTopicHeroClick(snapping: .compact, y: 244, expansion: 0, travel: travel, reduced: false)
        #expect(snap.duration == .milliseconds(160))
        #expect(snap.frame(at: 0.5).y == 232)
        #expect(snap.frame(at: 1).y == travel)
        #expect(snap.frame(at: 0.5).expansion == 0)
    }

    @MainActor
    @Test("A wheel burst settles once and cancelled or out-of-band sessions cannot settle", .timeLimit(.minutes(1)))
    func scrollEndOwnership() async throws {
        let end = UnifiedTopicScrollEnd()
        let (settlements, settled) = AsyncStream<Int>.makeStream()
        defer { end.reset(); settled.finish() }
        var events = settlements.makeAsyncIterator()
        var stops = 0
        end.noteWheel(nearEndpoint: true) { stops += 1; settled.yield(stops) }
        end.noteWheel(nearEndpoint: true) { stops += 1; settled.yield(stops) }
        end.noteUnconfirmedMovement()
        #expect(end.finishNativeTracking() == .none)
        try #require(await events.next() == 1)
        #expect(stops == 1)
        end.noteWheel(nearEndpoint: true) { stops += 1 }
        end.reset()
        end.noteWheel(nearEndpoint: true) { stops += 1 }
        end.noteWheel(nearEndpoint: false) { stops += 1 }
        end.noteWheel(nearEndpoint: true) { stops += 1 }
        end.notePhasedMovement()
        #expect(end.finishNativeTracking() == .now)
        #expect(end.finishNativeTracking() == .none)
        end.noteUnconfirmedMovement()
        #expect(end.finishNativeTracking() == .afterQuietInterval)
        end.noteUnconfirmedMovement()
        end.notePhasedMovement()
        #expect(end.finishNativeTracking() == .now)
        try await Task.sleep(for: .milliseconds(200))
        #expect(stops == 1)
    }
}
