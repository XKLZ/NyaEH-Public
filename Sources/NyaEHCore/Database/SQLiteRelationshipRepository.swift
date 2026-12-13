import Foundation
import GRDB

protocol RelationshipRepository: Sendable {
    func snapshot(_ space: RelationSpace, language: String?) throws -> RelationSnapshot
    func apply(_ patch: RelationPatch) throws
    func evidence(_ ids: [Int64]) throws -> [LibraryBook]
}

struct SQLiteRelationshipRepository: RelationshipRepository {
    let dbQueue: any DatabaseWriter

    static func creatorDecisions(_ db: Database) throws -> [CreatorRelation: WorkCharacterManualDecision] {
        var decisions: [CreatorRelation: WorkCharacterManualDecision] = [:]
        let cursor = try Row.fetchCursor(db, sql: "SELECT * FROM creator_relation_decisions")
        while let row = try cursor.next() {
            decisions[.init(artist: row["artist_tag_id"], group: row["group_tag_id"])] =
                WorkCharacterManualDecision(rawValue: row["decision"])
        }
        return decisions
    }

    private func records(_ db: Database, _ space: RelationSpace) throws -> [RelationKey: RelationRecord] {
        var result: [RelationKey: RelationRecord] = [:]
        let creators = space == .creators
        let cursor = try Row.fetchCursor(db, sql: creators ? "SELECT * FROM creator_relation_decisions" : "SELECT * FROM work_character_decisions")
        while let row = try cursor.next() {
            let p = RelationPair(row[creators ? "artist_tag_id" : "parody_tag_id"], row[creators ? "group_tag_id" : "character_tag_id"])
            result[.global(p)] = .init(target: p.left, excluded: row["decision"] as String == "excluded", time: row["updated_at"])
        }
        if !creators {
            let assigned = try Row.fetchCursor(db, sql: "SELECT * FROM book_work_character_assignments")
            while let row = try assigned.next() {
                result[.assignment(book: row["book_id"], character: row["character_tag_id"])] =
                    .init(target: row["parody_tag_id"], time: row["updated_at"])
            }
            let ignored = try Row.fetchCursor(db, sql: "SELECT * FROM book_work_character_suppressions")
            while let row = try ignored.next() {
                let p = RelationPair(row["parody_tag_id"], row["character_tag_id"])
                result[.ignored(book: row["book_id"], pair: p)] = .init(target: p.left, time: row["created_at"])
            }
        }
        return result
    }

    func apply(_ patch: RelationPatch) throws {
        try dbQueue.write { db in
            let creators = patch.space == .creators
            var current = try records(db, patch.space)
            for (key, change) in patch.changes {
                guard current[key] == change.before, let value = change.after ?? change.before else { throw RelationshipError.changed }
                let pair = key.pair(value)
                guard try Int.fetchOne(db, sql: """
                    SELECT COUNT(*) FROM tags l, tags r WHERE l.id = ? AND l.namespace = ?
                      AND r.id = ? AND r.namespace = ? AND (l.namespace <> 'parody' OR lower(trim(l.name)) NOT IN ('origin','original'))
                    """, arguments: [pair.left, patch.space.left, pair.right, patch.space.right]) == 1 else {
                    throw RelationshipError.changed
                }
                if let id = key.book {
                    guard !creators else { throw RelationshipError.changed }
                    if change.after != nil {
                        guard try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM book_tags WHERE book_id = ? AND tag_id IN (?,?)",
                                               arguments: [id, pair.left, pair.right]) == 2 else { throw RelationshipError.changed }
                    }
                }
                current[key] = change.after
            }
            // A new exception since the preview must never be silently cleared.
            // Check the complete post-transaction image, independent of patch order.
            for (key, record) in current {
                if case .assignment = key, current[.global(key.pair(record))]?.excluded == true {
                    throw RelationshipError.changed
                }
            }
            for (key, change) in patch.changes {
                switch key {
                case .global(let p):
                    let table = creators ? "creator_relation_decisions" : "work_character_decisions"
                    let columns = creators ? "artist_tag_id = ? AND group_tag_id = ?" : "parody_tag_id = ? AND character_tag_id = ?"
                    try db.execute(sql: "DELETE FROM \(table) WHERE \(columns)", arguments: [p.left, p.right])
                    if let next = change.after {
                        try db.execute(sql: "INSERT INTO \(table) VALUES (?,?,?,?)",
                                       arguments: [p.left, p.right, next.excluded ? "excluded" : "confirmed", next.time])
                    }
                case .assignment(let id, let character):
                    try db.execute(sql: "DELETE FROM book_work_character_assignments WHERE book_id = ? AND character_tag_id = ?",
                                   arguments: [id, character])
                    if let next = change.after {
                        try db.execute(sql: "INSERT INTO book_work_character_assignments VALUES (?,?,?,?)",
                                       arguments: [id, character, next.target, next.time])
                    }
                case .ignored(let id, let p):
                    try db.execute(sql: "DELETE FROM book_work_character_suppressions WHERE book_id = ? AND parody_tag_id = ? AND character_tag_id = ?",
                                   arguments: [id, p.left, p.right])
                    if let next = change.after {
                        try db.execute(sql: "INSERT INTO book_work_character_suppressions VALUES (?,?,?,?)",
                                       arguments: [id, p.left, p.right, next.time])
                    }
                }
            }
        }
    }

    func evidence(_ ids: [Int64]) throws -> [LibraryBook] {
        guard !ids.isEmpty else { return [] }
        return try dbQueue.read { db in
            try Task.checkCancellation()
            let marks = ids.map { _ in "?" }.joined(separator: ",")
            return try Row.fetchAll(db, sql: "SELECT * FROM library_books WHERE id IN (\(marks)) AND is_user_hidden = 0 ORDER BY id DESC",
                                    arguments: StatementArguments(ids)).map(SQLiteLibraryBookRepository.book(from:))
        }
    }

    func snapshot(_ space: RelationSpace, language: String?) throws -> RelationSnapshot {
        try dbQueue.read { db in
            try Task.checkCancellation()
            var data = RelationSnapshot(space: space)
            data.records = try records(db, space)
            let predicate = """
                tags.namespace IN (?, ?) AND (tags.namespace <> 'parody' OR lower(trim(tags.name)) NOT IN ('origin','original'))
                """
            let sql = SQLiteWorkDetailRepository.tagSummarySQL(includesTranslations: language != nil, predicate: predicate)
            let tags = try Row.fetchCursor(db, sql: sql, arguments: StatementArguments([language, space.left, space.right].compactMap { $0 }))
            while let row = try tags.next() {
                try Task.checkCancellation()
                let tag = SQLiteWorkDetailRepository.displaySummary(row: row, prefix: "")
                data.tags[tag.id] = tag
            }
            let rows = try Row.fetchCursor(db, sql: """
                SELECT b.id, b.version_group_id, bt.tag_id FROM library_books b
                JOIN book_tags bt ON b.id = bt.book_id JOIN tags ON tags.id = bt.tag_id
                WHERE b.is_user_hidden = 0 AND \(predicate)
                """, arguments: [space.left, space.right])
            while let row = try rows.next() {
                try Task.checkCancellation()
                let id: Int64 = row["id"], tag: Int64 = row["tag_id"]
                data.editions[id, default: .init()].groupID = row["version_group_id"]
                if data.tags[tag]?.namespace == space.left { data.editions[id]?.left.insert(tag) }
                else { data.editions[id]?.right.insert(tag) }
            }
            for (key, value) in data.records {
                if case .global(let pair) = key {
                    data.links[pair] = .init(source: value.excluded ? .excluded : .manual)
                }
            }
            if space == .works { try Self.projectWorks(db, &data) }
            else { try Self.projectCreators(db, &data) }
            data.index()
            // A hidden-only credit is not an entry point into another book. Deliberate
            // links and standalone local profiles still have to be manageable.
            data.tags = data.tags.filter { id, tag in
                data.booksByTag[id] != nil || data.linksByTag[id] != nil || tag.visualProfile != nil || tag.count == 0
            }
            return data
        }
    }

    static func projectCreators(_ db: Database, _ data: inout RelationSnapshot) throws {
        let credits = data.editions.mapValues { EditionCreatorCredits(artists: $0.left, groups: $0.right) }
        var conflicts: [Int64: Set<CreatorRelation>] = [:]
        let links = CreatorRelation.resolve(credits, decisions: try creatorDecisions(db), conflicts: &conflicts)
        for (pair, evidence) in links {
            data.links[RelationPair(pair.artist, pair.group)] = .init(source: evidence.manual ? .manual : evidence.inferred ? .inferred : .indexed)
        }
        for (id, row) in credits {
            try Task.checkCancellation()
            let pairs = row.artists.flatMap { artist in row.groups.compactMap { group -> RelationPair? in
                let p = RelationPair(artist, group)
                guard let link = data.links[p], link.source != .excluded else { return nil }
                if link.source == .inferred && links[CreatorRelation(artist: artist, group: group)]?.editions.contains(id) != true { return nil }
                return p
            }}
            let anchors = pairs.filter { data.links[$0]?.source != .inferred }
            for p in pairs {
                data.links[p]?.editions.insert(id)
                if data.links[p]?.source == .inferred { data.links[p]?.anchors[id] = anchors }
            }
            if let disputed = conflicts[id] {
                data.conflicts[id] = Set(disputed.map { RelationPair($0.artist, $0.group) })
            }
        }
    }

    static func projectWorks(_ db: Database, _ data: inout RelationSnapshot) throws {
        var indexed: [Int64: Set<WorkCharacterPair>] = [:], manual: [Int64: Set<WorkCharacterPair>] = [:]
        var excluded: [Int64: Set<WorkCharacterPair>] = [:]
        let cursor = try Row.fetchCursor(db, sql: """
            SELECT DISTINCT parody_tag_id, character_tag_id FROM book_work_character_links l
            JOIN library_books b ON b.id = l.book_id WHERE b.is_user_hidden = 0
            """)
        while let row = try cursor.next() {
            let p = RelationPair(row["parody_tag_id"], row["character_tag_id"])
            guard data.tags[p.left] != nil else { continue }
            indexed[p.right, default: []].insert(p.workPair)
            if data.links[p] == nil { data.links[p] = .init(source: .indexed) }
        }
        for (p, link) in data.links {
            if link.source == .manual { manual[p.right, default: []].insert(p.workPair) }
            if link.source == .excluded { excluded[p.right, default: []].insert(p.workPair) }
        }
        var ignored: [Int64: Set<WorkCharacterPair>] = [:]
        for (key, _) in data.records {
            if case .ignored(let id, let p) = key { ignored[id, default: []].insert(p.workPair) }
        }
        for (id, edition) in data.editions where !edition.left.isEmpty && !edition.right.isEmpty {
            try Task.checkCancellation()
            let confirmed = Set(edition.right.flatMap { manual[$0] ?? [] })
            let direct = Set(edition.right.flatMap { indexed[$0] ?? [] })
            let denied = Set(edition.right.flatMap { excluded[$0] ?? [] })
            let assigned = Set(edition.right.compactMap { character -> WorkCharacterPair? in
                let key = RelationKey.assignment(book: id, character: character)
                guard let record = data.records[key], edition.left.contains(record.target) else { return nil }
                return key.pair(record).workPair
            })
            let claims = WorkCharacterClaimResolver.resolve(works: edition.left, characters: edition.right,
                confirmed: confirmed, excluded: denied, indexed: direct, suppressed: ignored[id] ?? [], assigned: assigned)
            for (wc, claim) in claims {
                let p = RelationPair(wc.workID, wc.characterID)
                if data.links[p] == nil || claim.source == .automatic && data.links[p]?.source == .edition {
                    data.links[p] = .init(source: claim.source == .automatic ? .inferred : .edition, editions: data.links[p]?.editions ?? [])
                }
                data.links[p]?.editions.insert(id)
                if claim.source == .automatic {
                    data.links[p]?.anchors[id] = claim.evidence.map { RelationPair($0.workID, $0.characterID) }
                }
            }
            let known = confirmed.union(direct).subtracting(denied)
            for c in edition.right where !claims.keys.contains(where: { $0.characterID == c }) {
                let options = known.filter { $0.characterID == c && edition.left.contains($0.workID) }
                if options.count > 1 {
                    data.conflicts[id, default: []].formUnion(options.map { RelationPair($0.workID, c) })
                }
            }
        }
    }
}

extension BookLibraryService {
    var relationships: SQLiteRelationshipRepository {
        get throws { SQLiteRelationshipRepository(dbQueue: try fileRepository.dbQueue) }
    }
}
