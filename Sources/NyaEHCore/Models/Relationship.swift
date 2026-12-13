import Foundation

enum RelationSpace: CaseIterable, Sendable {
    case creators, works
    var left: String { self == .creators ? "artist" : "parody" }
    var right: String { self == .creators ? "group" : "character" }
    var title: L10nKey { self == .creators ? .authorsAndGroups : .worksAndCharacters }
}

struct RelationPair: Hashable, Sendable {
    let left: Int64
    let right: Int64
    init(_ left: Int64, _ right: Int64) { self.left = left; self.right = right }
    func peer(of id: Int64) -> Int64 { id == left ? right : left }
    var workPair: WorkCharacterPair { .init(workID: left, characterID: right) }
}

enum RelationSource: CaseIterable, Sendable {
    case manual, indexed, inferred, edition, excluded
    var title: L10nKey {
        switch self {
        case .manual: .relManual
        case .indexed: .relIndexed
        case .inferred: .relInferred
        case .edition: .relEdition
        case .excluded: .relExcluded
        }
    }
}

struct RelationLink: Sendable {
    var source: RelationSource
    var editions = Set<Int64>()
    var anchors: [Int64: [RelationPair]] = [:]
}

struct RelationEdition: Sendable {
    var left = Set<Int64>()
    var right = Set<Int64>()
    var groupID: Int64?
    func contains(_ pair: RelationPair) -> Bool { left.contains(pair.left) && right.contains(pair.right) }
}

struct RelationSnapshot: Sendable {
    let space: RelationSpace
    var tags: [Int64: TagDisplaySummary] = [:]
    var editions: [Int64: RelationEdition] = [:]
    var records: [RelationKey: RelationRecord] = [:]
    var links: [RelationPair: RelationLink] = [:]
    var conflicts: [Int64: Set<RelationPair>] = [:]
    var linksByTag: [Int64: [RelationPair]] = [:]
    var conflictsByTag: [Int64: [Int64]] = [:]
    var booksByTag: [Int64: Set<Int64>] = [:]
    var changed: [Int64: Int64] = [:]
    var ignoredByTag: [Int64: Set<Int64>] = [:]

    func pair(_ subject: Int64, _ peer: Int64) -> RelationPair {
        tags[subject]?.namespace == space.left ? .init(subject, peer) : .init(peer, subject)
    }

    func common(_ pair: RelationPair) -> Set<Int64> {
        (booksByTag[pair.left] ?? []).intersection(booksByTag[pair.right] ?? [])
    }

    func count(_ ids: Set<Int64>) -> Int {
        Set(ids.map { id in editions[id]?.groupID.map { -$0 } ?? id }).count
    }

    mutating func index() {
        for (id, edition) in editions {
            for tag in edition.left.union(edition.right) { booksByTag[tag, default: []].insert(id) }
        }
        for pair in links.keys {
            linksByTag[pair.left, default: []].append(pair)
            linksByTag[pair.right, default: []].append(pair)
        }
        for (book, pairs) in conflicts {
            for tag in Set(pairs.flatMap { [$0.left, $0.right] }) {
                conflictsByTag[tag, default: []].append(book)
            }
        }
        for (key, value) in records {
            let pair = key.pair(value)
            if case .ignored(let book, _) = key, editions[book]?.contains(pair) == true {
                ignoredByTag[pair.left, default: []].insert(book)
                ignoredByTag[pair.right, default: []].insert(book)
            }
            for id in [pair.left, pair.right] { changed[id] = max(changed[id] ?? 0, value.time) }
        }
    }
}

enum RelationKey: Hashable, Sendable {
    case global(RelationPair)
    case assignment(book: Int64, character: Int64)
    case ignored(book: Int64, pair: RelationPair)

    func pair(_ record: RelationRecord) -> RelationPair {
        switch self {
        case .global(let p), .ignored(_, let p): return p
        case .assignment(_, let character): return RelationPair(record.target, character)
        }
    }
    var book: Int64? {
        switch self {
        case .global: nil
        case .assignment(let id, _), .ignored(let id, _): id
        }
    }
}

struct RelationRecord: Equatable, Sendable {
    // The target is the work for an assignment, or the left tag for a pair decision.
    let target: Int64
    var excluded = false
    let time: Int64
}

struct RelationChange: Equatable, Sendable {
    let before: RelationRecord?
    let after: RelationRecord?
}

struct RelationPatch: Sendable {
    let space: RelationSpace
    var changes: [RelationKey: RelationChange] = [:]
    var reversed: Self {
        Self(space: space, changes: changes.mapValues { RelationChange(before: $0.after, after: $0.before) })
    }
    var clearedAssignments: Int {
        changes.filter { key, change in
            if case .assignment = key { return change.after == nil }
            return false
        }.count
    }
}

extension RelationSnapshot {
    func decisions(_ pairs: Set<RelationPair>, _ decision: WorkCharacterManualDecision?) -> RelationPatch {
        var patch = RelationPatch(space: space)
        let now = Timestamp.nowMilliseconds()
        for pair in pairs {
            let key = RelationKey.global(pair)
            let old = records[key]
            if old?.excluded == decision.map({ $0 == .excluded }) { continue }
            let next = decision.map { RelationRecord(target: pair.left, excluded: $0 == .excluded, time: now) }
            patch.changes[key] = .init(before: old, after: next)
        }
        if decision == .excluded, space == .works {
            for (key, value) in records {
                if case .assignment = key, pairs.contains(key.pair(value)) {
                    patch.changes[key] = .init(before: value, after: nil)
                }
            }
        }
        return patch
    }

    func local(_ key: RelationKey, target: Int64?) -> RelationPatch {
        let after = target.map { RelationRecord(target: $0, time: Timestamp.nowMilliseconds()) }
        return RelationPatch(space: space, changes: [key: .init(before: records[key], after: after)])
    }
}

enum RelationshipError: Error { case changed }
