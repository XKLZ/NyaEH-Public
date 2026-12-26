import SwiftUI

struct RelationDirection: Hashable, Sendable {
    var space: RelationSpace = .creators
    var reverse = false
    var namespace: String { reverse ? space.right : space.left }
    var other: String { reverse ? space.left : space.right }
    var title: L10nKey {
        if space == .creators { return reverse ? .tagNamespaceGroup : .tagNamespaceArtist }
        return reverse ? .tagCategoryCharacter : .tagCategoryWork
    }
}

enum RelationTab: CaseIterable, Sendable {
    case linked, pending, conflicts, excluded
    var title: L10nKey {
        switch self {
        case .linked: .relLinked
        case .pending: .relPending
        case .conflicts: .relConflicts
        case .excluded: .relExcluded
        }
    }
}

enum RelationScope: CaseIterable, Sendable {
    case all, pending, conflicts, unlinked
    var title: L10nKey {
        switch self {
        case .all: .resourceUIAll
        case .pending: .relPending
        case .conflicts: .relConflicts
        case .unlinked: .relUnlinked
        }
    }
}

enum RelationOrder: CaseIterable, Sendable {
    case name, count, books, tasks, modified
    var title: L10nKey {
        switch self {
        case .name: .filesName
        case .count: .relCount
        case .books: .resourceUIBookCount
        case .tasks: .relTasks
        case .modified: .relModified
        }
    }
    var symbol: String {
        switch self {
        case .name: "character.text.justify"
        case .count: "link"
        case .books: "books.vertical"
        case .tasks: "checklist"
        case .modified: "clock.badge"
        }
    }
}

struct RelationBrowse: Sendable {
    var query = ""
    var scope = RelationScope.all
    var source: RelationSource?
    var order = RelationOrder.books
    var ascending = false
    var subject: Int64?
    var tab = RelationTab.linked
    var listAnchor: Int64?
    var rowAnchor: Int64?
}

struct RelationRow: Identifiable, Sendable {
    let tag: TagDisplaySummary
    let linked, pending, conflicts, books: Int
    let changed: Int64
    var id: Int64 { tag.id }
    func matches(_ scope: RelationScope) -> Bool {
        switch scope {
        case .all: true
        case .pending: pending > 0
        case .conflicts: conflicts > 0
        case .unlinked: linked == 0
        }
    }
    func value(_ sort: RelationOrder) -> Int64 {
        switch sort {
        case .name: 0
        case .count: Int64(linked)
        case .books: Int64(books)
        case .tasks: Int64(pending + conflicts)
        case .modified: changed
        }
    }
}

extension TagDisplaySummary {
    func matchesRelationship(_ query: String) -> Bool {
        query.isEmpty || [name, rawValue, displayText, displayName].contains { $0.localizedStandardContains(query) }
    }
}

enum RelationReview: Hashable {
    case link(RelationPair)
    case conflict(Int64)
}

extension RelationSnapshot {
    func rows(_ direction: RelationDirection, _ browse: RelationBrowse) throws -> [RelationRow] {
        var result: [RelationRow] = []
        for tag in tags.values where tag.namespace == direction.namespace {
            try Task.checkCancellation()
            guard tag.matchesRelationship(browse.query) else { continue }
            let pairs = linksByTag[tag.id] ?? []
            if let filter = browse.source, !pairs.contains(where: { links[$0]?.source == filter }) { continue }
            let types = pairs.compactMap { links[$0]?.source }
            result.append(.init(tag: tag, linked: types.count { $0 != .excluded }, pending: types.count { $0 == .inferred },
                                conflicts: conflictsByTag[tag.id]?.count ?? 0, books: count(booksByTag[tag.id] ?? []),
                                changed: changed[tag.id] ?? 0))
        }
        return try result.sorted { a, b in
            try Task.checkCancellation()
            let x = a.value(browse.order), y = b.value(browse.order)
            if x != y { return browse.ascending ? x < y : x > y }
            let cmp = a.tag.displayText.localizedStandardCompare(b.tag.displayText)
            if cmp == .orderedSame { return a.id < b.id }
            return (browse.ascending || browse.order != .name) == (cmp == .orderedAscending)
        }
    }

    var queue: [RelationReview] {
        let pairs = links.keys.filter { links[$0]?.source == .inferred }
            .sorted { ($0.left, $0.right) < ($1.left, $1.right) }
        return pairs.map(RelationReview.link) + conflicts.keys.sorted().map(RelationReview.conflict)
    }
}

struct RelationRead: Equatable {
    let space: RelationSpace
    let revision, profiles, request: Int
    let translate: Bool
}

struct RelationConfirmation: Identifiable {
    let id = UUID()
    let patch: RelationPatch
    let title: L10nKey
    let names: [String]
    var replaced: Int { patch.changes.values.count { $0.before != nil && $0.after != nil } }
}

@MainActor @Observable
final class RelationshipManagementStore {
    private let catalog: CatalogStore
    private let repository: (any RelationshipRepository)?
    private var saved: [RelationDirection: RelationBrowse] = [:]
    private var undoStack: [RelationPatch] = []
    private var redoStack: [RelationPatch] = []
    private var write: Task<Void, Never>?
    private var request = 0
    private var generation = 0
    private(set) var direction = RelationDirection()
    var browse = RelationBrowse()
    let browser = ResourceBrowserState()
    private(set) var data = RelationSnapshot(space: .creators)
    private(set) var allRows: [RelationRow] = []
    private(set) var loading = false
    private(set) var saving = false
    var error: String?
    var confirmation: RelationConfirmation?
    var adding = false
    var selection: Set<Int64> = []
    var expanded: Int64?
    var focusedBook: Int64?
    private var detailSubject: Int64?
    var service: BookLibraryService { catalog.resourceService }
    var focusPeers = false
    var localizer = AppLocalizer(language: .system)
    private(set) var reviewing = false
    private var reviewQueue: [RelationReview] = []
    private var resolved: Set<RelationReview> = []
    private(set) var reviewIndex = 0
    var reviewTotal: Int { reviewQueue.count }
    var currentReview: RelationReview? { reviewQueue.indices.contains(reviewIndex) ? reviewQueue[reviewIndex] : nil }
    var canUndo: Bool { !undoStack.isEmpty && !saving }
    var canRedo: Bool { !redoStack.isEmpty && !saving }
    var subject: TagDisplaySummary? { browse.subject.flatMap { data.tags[$0] } }
    var rows: [RelationRow] { allRows.filter { $0.matches(browse.scope) } }
    var query: String {
        get { browse.query }
        set {
            guard browse.query != newValue else { return }
            pendingSearch = nil
            browse.query = newValue
            reviewing = false
        }
    }

    init(catalog: CatalogStore, repository: (any RelationshipRepository)? = nil) {
        self.catalog = catalog
        self.repository = repository ?? (try? catalog.resourceService.relationships)
    }

    func read(_ translate: Bool) -> RelationRead {
        .init(space: direction.space, revision: catalog.relationshipRevision,
              profiles: catalog.tagSummaryRevision, request: request, translate: translate)
    }

    func assetURL(_ path: String) -> URL? { catalog.tagVisualAssetURL(relativePath: path) }
    func reload() { request &+= 1 }

    func load(_ input: RelationRead) async {
        generation &+= 1
        let token = generation
        loading = true
        defer { if token == generation { loading = false } }
        do {
            guard let repository else { throw NyaEHError.databaseMaintenanceUnavailable }
            let snapshot = try await Task.detached(priority: .userInitiated) {
                try repository.snapshot(input.space, language: input.translate ? EhTagTranslationCache.languageCode : nil)
            }.cancellableValue
            guard !Task.isCancelled, token == generation, input == read(input.translate) else { return }
            data = snapshot
            if let detailSubject, browse.subject == detailSubject {
                if data.tags[detailSubject] == nil {
                    clearSelection()
                    self.error = localizer.string(.detailTargetUnavailable)
                } else if let book = focusedBook, data.booksByTag[detailSubject]?.contains(book) != true {
                    // The relationship browser deliberately excludes hidden editions.
                    clearSelection()
                    self.error = localizer.string(.detailTargetUnavailable)
                } else if let peer = expanded, data.tags[peer] == nil {
                    expanded = nil
                    self.error = localizer.string(.detailTargetUnavailable)
                }
            }
            if reviewing { reconcileReview() }
        } catch {
            if !Task.isCancelled, token == generation { self.error = error.localizedDescription }
        }
    }

    struct Filter: Equatable {
        let direction: RelationDirection
        let query: String
        let order: RelationOrder
        let ascending: Bool
        let source: RelationSource?
        let generation: Int
        let loading: Bool
    }
    var filter: Filter {
        .init(direction: direction, query: query, order: browse.order, ascending: browse.ascending,
              source: browse.source, generation: generation, loading: loading)
    }
    @ObservationIgnored private var projectedFilter: Filter?
    @ObservationIgnored private var pendingSearch: Filter?

    // Return can arrive before the last keystroke's background projection.
    func submitSearch() {
        guard !saving else { return }
        pendingSearch = filter
        if projectedFilter == filter { finishSearch() }
    }

    private func finishSearch() {
        guard let submitted = pendingSearch else { return }
        pendingSearch = nil
        guard submitted.direction == direction, submitted.query == query, let first = rows.first else { return }
        select(first.id)
        browse.listAnchor = first.id
        browser.listFocusRequest = UUID()
    }

    func project(_ input: Filter) async {
        guard !loading, direction.space == data.space else { return }
        do {
            let rows = try await Task.detached(priority: .userInitiated) { [data, browse] in
                try data.rows(input.direction, browse)
            }.cancellableValue
            guard !Task.isCancelled, input == filter else { return }
            allRows = rows
            projectedFilter = input
            finishSearch()
            reconcileSelection()
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    func selectDirection(_ next: RelationDirection) {
        guard !saving, next != direction else { return }
        if reviewing { finishReview() }
        pendingSearch = nil
        projectedFilter = nil
        detailSubject = nil
        saved[direction] = browse
        direction = next
        browse = saved[next] ?? RelationBrowse()
        allRows = []
        if data.space != next.space { data = .init(space: next.space) }
        clearSelection()
        reviewing = false
    }

    func locate(_ tag: TagDisplaySummary, book: Int64? = nil, peer: Int64? = nil) {
        let space: RelationSpace = ["artist", "group"].contains(tag.namespace) ? .creators : .works
        selectDirection(.init(space: space, reverse: tag.namespace == space.right))
        resetFilters()
        select(tag.id)
        browse.listAnchor = tag.id
        detailSubject = book == nil ? nil : tag.id
        focusedBook = book
        expanded = peer
        // Edition evidence is the top row. Scrolling straight to a peer would hide it.
        browse.rowAnchor = book == nil ? peer : nil
    }

    func resetFilters() {
        reviewing = false
        browse.query = ""
        scope(.all)
    }

    func filterSource(_ source: RelationSource?) {
        scope(.all)
        browse.source = source
        tab(source == .excluded ? .excluded : .linked)
    }

    func scope(_ scope: RelationScope) {
        pendingSearch = nil
        reviewing = false
        browse.source = nil
        browse.scope = scope
        tab(scope == .conflicts ? .conflicts : scope == .pending ? .pending : .linked)
        reconcileSelection()
    }

    func reconcileSelection() {
        guard !reviewing, !loading, !adding else { return }
        let candidates = rows
        if !candidates.contains(where: { $0.id == browse.subject }) {
            // Keep the deep link while its snapshot is loading or the target is unavailable.
            if let detailSubject, detailSubject == browse.subject, data.tags[detailSubject] == nil { return }
            let open = browser.listOpen
            select(candidates.first?.id)
            browser.listOpen = open
        }
        selection.formIntersection(peers(browse.tab).map(\.id))
    }

    func clearSelection() { expanded = nil; selection = []; focusedBook = nil }
    func select(_ id: Int64?) {
        detailSubject = nil
        pendingSearch = nil
        focusPeers = false
        clearSelection()
        browse.subject = id
        browse.rowAnchor = nil
        browser.listOpen = false
    }
    func tab(_ next: RelationTab) { clearSelection(); browse.tab = next; browse.rowAnchor = nil }
    func peers(_ tab: RelationTab) -> [TagDisplaySummary] {
        guard let id = browse.subject else { return [] }
        return data.linksByTag[id, default: []].compactMap { pair -> TagDisplaySummary? in
            guard let link = data.links[pair], browse.source == nil || browse.source == link.source else { return nil }
            let matches = switch tab {
            case .pending: link.source == .inferred
            case .linked: link.source != .excluded
            case .excluded: link.source == .excluded
            case .conflicts: false
            }
            return matches ? data.tags[pair.peer(of: id)] : nil
        }.sorted { $0.displayText.localizedStandardCompare($1.displayText) == .orderedAscending }
    }

    func evidence(_ ids: [Int64]) async throws -> [LibraryBook] {
        guard let repository else { throw NyaEHError.databaseMaintenanceUnavailable }
        return try await Task.detached { try repository.evidence(ids) }.cancellableValue
    }

    func decide(_ peers: Set<Int64>, _ choice: WorkCharacterManualDecision?) {
        guard let subject else { return }
        decidePairs(Set(peers.map { data.pair(subject.id, $0) }), choice)
    }

    func decidePairs(_ pairs: Set<RelationPair>, _ choice: WorkCharacterManualDecision?) {
        let patch = data.decisions(pairs, choice)
        let title: L10nKey = choice == .confirmed ? .relConfirm : choice == .excluded ? .relExclude : .relReset
        let prompt = choice == .excluded || (choice == nil && pairs.count > 1)
            || (choice != nil && patch.changes.values.contains { $0.before != nil })
        submit(patch, title, prompt: prompt)
    }

    func local(_ key: RelationKey, _ target: Int64?) {
        let patch = data.local(key, target: target)
        let title: L10nKey = if case .assignment = key { target == nil ? .relClear : .relAssign }
                             else { target == nil ? .relRestore : .relIgnore }
        submit(patch, title, prompt: target != nil && data.records[key] != nil)
    }

    func submit(_ patch: RelationPatch, _ title: L10nKey, prompt: Bool) {
        guard !saving, !patch.changes.isEmpty else { return }
        if prompt {
            let names = patch.changes.compactMap { key, change -> String? in
                guard let record = change.after ?? change.before else { return nil }
                let pair = key.pair(record)
                guard let a = data.tags[pair.left], let b = data.tags[pair.right] else { return nil }
                return a.displayText + " ↔ " + b.displayText
            }
            confirmation = .init(patch: patch, title: title, names: Array(Set(names)).sorted())
        } else { commit(patch) }
    }

    enum Action { case edit, undo, redo }
    func undo() { if let patch = undoStack.last { commit(patch.reversed, action: .undo) } }
    func redo() { if let patch = redoStack.last { commit(patch, action: .redo) } }

    func commit(_ patch: RelationPatch, action: Action = .edit) {
        guard !saving, !patch.changes.isEmpty else { return }
        guard let repository else { error = NyaEHError.databaseMaintenanceUnavailable.localizedDescription; return }
        confirmation = nil
        saving = true
        error = nil
        // Owned by the window store through commit. Navigation cancels reads only.
        write = Task {
            defer { saving = false; write = nil }
            do {
                try await Task.detached(priority: .userInitiated) { try repository.apply(patch) }.value
                switch action {
                case .edit:
                    undoStack.append(patch)
                    if undoStack.count > 50 { undoStack.removeFirst() }
                    redoStack.removeAll()
                case .undo: redoStack.append(undoStack.removeLast())
                case .redo: undoStack.append(redoStack.removeLast())
                }
                adding = false
                selection = []
                catalog.relationshipsChanged()
            } catch {
                self.error = error is RelationshipError ? localizer.string(.relChanged) : error.localizedDescription
            }
        }
    }

    func startReview() {
        resetFilters()
        resolved.removeAll()
        reviewQueue = data.queue
        reviewIndex = 0
        reviewing = true
        showReview()
    }
    func finishReview() { reviewing = false; clearSelection(); reconcileSelection() }
    func advance(_ offset: Int) {
        guard offset != 0 else { return }
        var next = max(0, min(reviewIndex + offset, reviewQueue.count))
        while reviewQueue.indices.contains(next) {
            let available: Bool = switch reviewQueue[next] {
            case .link(let pair): data.links[pair] != nil
            case .conflict(let id): data.conflicts[id] != nil
            }
            if available { break }
            if next == 0 && offset < 0 { return }
            next += offset
        }
        reviewIndex = next
        showReview()
    }

    private func reconcileReview() {
        let pending = data.queue
        let active = Set(pending)
        let previous = currentReview
        var history = Array(reviewQueue.prefix(reviewIndex))
        if let previous, !active.contains(previous) {
            history.append(previous)
            resolved.insert(previous)
        }
        // A previously resolved item can become pending again on Undo. A skipped
        // one, on the other hand, should stay behind the cursor for this pass.
        let reopened = resolved.intersection(active)
        history.removeAll { reopened.contains($0) }
        resolved.subtract(reopened)
        let visited = Set(history)
        var remaining = pending.filter { !visited.contains($0) }
        if let previous, active.contains(previous) {
            remaining.removeAll { $0 == previous }
            remaining.insert(previous, at: 0)
        }
        reviewQueue = history + remaining
        reviewIndex = history.count
        showReview()
    }

    private func showReview() {
        guard let currentReview else { clearSelection(); return }
        let p: RelationPair
        switch currentReview {
        case .link(let pair): p = pair
        case .conflict(let id):
            guard let pair = data.conflicts[id]?.min(by: { ($0.left, $0.right) < ($1.left, $1.right) }) else { return }
            p = pair
        }
        let id = direction.reverse ? p.right : p.left
        select(id)
        browse.listAnchor = id
        if case .conflict(let book) = currentReview {
            tab(.conflicts)
            focusedBook = book
        } else {
            if let link = data.links[p] {
                tab(link.source == .excluded ? .excluded : link.source == .inferred ? .pending : .linked)
            } else { tab(.linked) }
            expanded = p.peer(of: id)
            browse.rowAnchor = expanded
        }
    }
}
