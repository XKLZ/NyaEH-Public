import Foundation
import Observation

/// Owned by the main window. A detail visit covers the session without ending it.
@MainActor @Observable
final class HomeShuffleSession {
    private let picker = HomeShufflePicker()
    @ObservationIgnored private var seen: Set<HomeShuffleSlot> = []
    private(set) var request: UUID?
    private(set) var round: HomeShuffleRound?
    private(set) var started: ContinuousClock.Instant?
    private(set) var revealed = false
    private(set) var preparing = false
    private var skipRequested = false

    var isPresented: Bool { request != nil }

    func toggle() {
        if isPresented { dismiss() }
        else { begin() }
    }

    func begin() {
        guard !isPresented || (revealed && !preparing && round?.covers.count != 1) else { return }
        preparing = true
        skipRequested = false
        request = UUID()
    }

    func dismiss() {
        request = nil
        seen.removeAll()
        round = nil
        started = nil
        preparing = false
        revealed = false
    }

    func liveBook(_ id: LibraryBook.ID, in catalog: CatalogStore) -> LibraryBook? {
        guard let book = catalog.book(id: id),
              HomeShuffleSlot.eligible(book, deleting: catalog.deletingBookIDs) else { return nil }
        return book
    }

    func invalidate() {
        guard isPresented else { return }
        round = nil
        started = nil
        revealed = false
        preparing = true
        request = UUID()
    }

    // The overlay's task(id:) owns both the draw and the animation deadline.
    func run(_ id: UUID, catalog: CatalogStore, reduceMotion: Bool) async {
        guard request == id, preparing else { return }
        do {
            let departure = ContinuousClock.now.advanced(by: .milliseconds(120))
            let next = try await picker.draw(books: catalog.books, deleting: catalog.deletingBookIDs,
                                             seen: seen, previous: round?.winner)
            if next?.returning == true && !reduceMotion && !skipRequested {
                try await ContinuousClock().sleep(until: departure)
            }
            guard !Task.isCancelled, request == id else { return }
            preparing = false
            round = next
            revealed = false
            started = nil
            guard let next else { return }
            guard liveBook(next.winner, in: catalog) != nil else { invalidate(); return }
            if !reduceMotion && !skipRequested && next.covers.count > 1 {
                let now = ContinuousClock.now
                started = now
                try await ContinuousClock().sleep(until: now.advanced(by: .seconds(next.duration)))
            }
            guard !Task.isCancelled, request == id else { return }
            finish(in: catalog)
        } catch is CancellationError {
            return
        } catch {
            dismiss()
        }
    }

    func finish(in catalog: CatalogStore) {
        if preparing { skipRequested = true; return }
        guard let round, !revealed else { return }
        guard liveBook(round.winner, in: catalog) != nil else { invalidate(); return }
        if round.resetsHistory { seen.removeAll(keepingCapacity: true) }
        seen.insert(round.slot)
        started = nil
        revealed = true
    }
}
