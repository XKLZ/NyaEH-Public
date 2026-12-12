import Foundation

/// A history entry describes the reverse of one committed move gesture. Never
/// rebuild it just from current paths: the same name may now denote another file.
struct LibraryFileReversal: Sendable {
    private(set) var moves: [LibraryFileOperation]
    let parents: [String: LibraryFileIdentity]

    init(_ review: LibraryFileReview, completed: Set<UUID>) {
        parents = review.sourceParents.merging(review.parents) { old, _ in old }
        moves = review.plan.operations.compactMap { op in
            guard completed.contains(op.id), op.action == .move, let input = op.input else { return nil }
            func moved(_ entry: LibraryFileEntry) -> LibraryFileEntry {
                let path = FilePath.replacing(entry.source, input.source, op.target)
                return .init(source: path, identity: entry.identity, path: path, hidden: entry.hidden)
            }
            return .init(action: .move, input: moved(input), target: input.source, contents: op.contents.map(moved))
        }
    }

    func excluding(_ done: Set<UUID>) -> Self? {
        var rest = self
        rest.moves.removeAll { done.contains($0.id) }
        return rest.moves.isEmpty ? nil : rest
    }

    /// Revalidate the old parent and the exact tree. Undo never incorporates
    /// new files added to a moved folder or resolves a conflict by renaming.
    func validate(_ review: LibraryFileReview) throws {
        guard review.conflicts.isEmpty else { throw LibraryFileIssue.conflict }
        guard review.plan.operations == moves else { throw LibraryFileIssue.changed }
        for (path, current) in review.parents.merging(review.sourceParents, uniquingKeysWith: { old, _ in old }) {
            guard parents[path]?.sameObject(as: current) == true else { throw LibraryFileIssue.changed }
        }
    }
}

struct LibraryFileResult {
    let completed: [String]
    let remaining: [String]
    let skipped: [String]
    let copied: Bool
    let failure: String?
    var uncertain: [String] = []
}

enum LibraryFileHistoryAction {
    case user, undo, redo
}
