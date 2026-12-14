import Foundation
import Observation

/// The source is re-read after a decision. Mutations can also invalidate adjacent suggestions.
@MainActor
struct ManagementReviewSource<Preview> {
    let ids: (ManagementSide) -> [String]
    let resolve: (ManagementSide, String) -> Preview?
    let decide: (Preview, Bool, @escaping (ManagementReviewResult) -> Void) -> Void
}

@MainActor @Observable
final class ManagementReviewState<Preview> {
    private(set) var side: ManagementSide?
    private(set) var selectedID: String?
    private(set) var preview: Preview?
    private(set) var createdID: String?
    private(set) var error: String?
    private(set) var changed = false
    private(set) var completed = 0
    private var pending: UUID?
    private var orderedIDs: [String] = []

    var saving: Bool { pending != nil }

    func close() {
        side = nil
        pending = nil
        preview = nil
        selectedID = nil
        createdID = nil
        error = nil
        changed = false
        completed = 0
        orderedIDs = []
    }

    func choose(_ side: ManagementSide, _ id: String?, in source: ManagementReviewSource<Preview>) {
        guard !saving else { return }
        if self.side != side { close() }
        self.side = side
        let ids = source.ids(side)
        select(id ?? ids.first, ids: ids, source: source)
    }

    private func select(_ id: String?, ids: [String], source: ManagementReviewSource<Preview>) {
        guard let side else { return }
        error = nil
        orderedIDs = ids
        preview = id.flatMap { source.resolve(side, $0) }
        selectedID = preview == nil ? nil : id
        changed = id != nil && preview == nil
    }

    /// Search only changes the visible queue. A filtered-out preview remains pinned.
    func reconcile(_ source: ManagementReviewSource<Preview>) {
        guard let side, !saving else { return }
        let ids = source.ids(side)
        if let selectedID {
            if source.resolve(side, selectedID) == nil {
                advance(in: source, stale: true)
            } else if ids.contains(selectedID) {
                orderedIDs = ids
            }
        } else if !ids.isEmpty {
            select(ids.first, ids: ids, source: source)
        }
    }

    func submit(accept: Bool, in source: ManagementReviewSource<Preview>) {
        guard !saving, let preview, let side, let selectedID else { return }
        orderedIDs = source.ids(side)
        error = nil
        changed = false
        let token = UUID()
        pending = token
        source.decide(preview, accept) { [weak self] result in
            guard let self, self.pending == token else { return }
            self.pending = nil
            switch result {
            case .success(let newID):
                if let newID { self.createdID = newID }
                self.completed += 1
                self.advance(in: source, stale: false)
            case .failed(let message):
                self.error = message
            case .stale:
                if source.resolve(side, selectedID) != nil {
                    self.select(selectedID, ids: source.ids(side), source: source)
                    self.changed = true
                } else {
                    self.advance(in: source, stale: true)
                }
            }
        }
    }

    private func advance(in source: ManagementReviewSource<Preview>, stale: Bool) {
        guard let side, let selectedID else { return }
        let ids = source.ids(side).filter { $0 != selectedID }
        let valid = Set(ids)
        let next = orderedIDs.firstIndex(of: selectedID).flatMap { index in
            orderedIDs.dropFirst(index + 1).first(where: valid.contains)
        }
        select(next ?? ids.first, ids: ids, source: source)
        changed = stale
    }
}
