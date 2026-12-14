import Foundation

/// Series membership does not affect the draw. A change of primary edition
/// does not give the same volume a second chance in the current cycle.
enum HomeShuffleSlot: Hashable, Sendable {
    case standalone(LibraryBook.ID)
    case version(Int64)

    init(_ book: LibraryBook) {
        self = book.versionGroupID.map(Self.version) ?? .standalone(book.id)
    }

    static func eligible(_ book: LibraryBook, deleting: Set<LibraryBook.DatabaseID>) -> Bool {
        book.exist && !book.isUserHidden && book.status != .missing && book.status != .broken
            && (book.versionGroupID == nil || book.isPrimaryVersion)
            && book.databaseID.map(deleting.contains) != true
    }
}

struct HomeShuffleRound: Sendable {
    let winner: LibraryBook.ID
    let slot: HomeShuffleSlot
    let resetsHistory: Bool
    // Offset zero is the landing position. IDs stay fixed throughout the animation.
    let covers: [LibraryBook.ID]
    let steps: Int
    let direction: Double
    let easing: Double
    let returning: Bool

    var duration: Double { returning ? 1.5 : 2.5 }
}

actor HomeShufflePicker {
    func draw(books: [LibraryBook], deleting: Set<Int64>, seen: Set<HomeShuffleSlot>,
              previous: LibraryBook.ID?) throws -> HomeShuffleRound? {
        var eligible = [Int]()
        var unseen = [Int]()
        var outgoing: Int?
        for i in books.indices {
            if i.isMultiple(of: 256) { try Task.checkCancellation() }
            guard HomeShuffleSlot.eligible(books[i], deleting: deleting) else { continue }
            eligible.append(i)
            if books[i].id == previous { outgoing = i }
            if !seen.contains(HomeShuffleSlot(books[i])) { unseen.append(i) }
        }
        guard !eligible.isEmpty else { return nil }
        let reset = unseen.isEmpty
        if reset {
            unseen = eligible
            if eligible.count > 1, let outgoing { unseen.removeAll { $0 == outgoing } }
        }
        guard let choice = unseen.randomElement() else { return nil }
        let winner = books[choice]
        // Only sample the handful of covers that can appear on stage.
        var covers = [winner.id]
        if let outgoing, outgoing != choice { covers.append(books[outgoing].id) }
        while covers.count < 12, !eligible.isEmpty {
            let index = Int.random(in: eligible.indices)
            eligible.swapAt(index, eligible.count - 1)
            let next = eligible.removeLast()
            if next != choice && next != outgoing { covers.append(books[next].id) }
        }
        let start = covers.count == 1 ? 0 : Int.random(in: 1..<covers.count)
        let steps = start + (covers.count > 1 && start < 5 ? covers.count : 0)
        let returning = outgoing != nil && outgoing != choice
        if returning { covers.swapAt(1, start) }
        return HomeShuffleRound(winner: winner.id, slot: HomeShuffleSlot(winner), resetsHistory: reset,
                                covers: covers, steps: steps, direction: Bool.random() ? 1 : -1,
                                easing: Double.random(in: 0.9...1.25), returning: returning)
    }
}
