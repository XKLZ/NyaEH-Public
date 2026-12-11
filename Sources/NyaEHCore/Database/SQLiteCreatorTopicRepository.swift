import Foundation
import GRDB

extension SQLiteWorkDetailRepository {
    func fetchCreatorTopic(tagID: Tag.DatabaseID, languageCode: String?) throws -> CreatorTopicDetail? {
        try dbQueue.read { db in
            let subjects = try Self.creatorTopicTags(db, ids: [tagID], language: languageCode)
            guard let subject = subjects[tagID], let kind = WorkCreatorKind(rawValue: subject.namespace) else { return nil }
            let credits = try Self.editionCredits(db)
            let relations = CreatorRelation.resolve(credits)
            var peers: [Tag.DatabaseID: CreatorRelation.Evidence] = [:]
            var artistCount: [Tag.DatabaseID: Int] = [:]
            for (pair, evidence) in relations {
                artistCount[pair.group, default: 0] += 1
                if kind == .artist && pair.artist == tagID { peers[pair.group] = evidence }
                if kind == .group && pair.group == tagID { peers[pair.artist] = evidence }
            }

            var owned: [LibraryBook.DatabaseID] = []
            var signed: [Tag.DatabaseID: [LibraryBook.DatabaseID]] = [:]
            var associated: [Tag.DatabaseID: [LibraryBook.DatabaseID]] = [:]
            var withGroup: Set<LibraryBook.DatabaseID> = []
            for (id, edition) in credits {
                let hasSubject = kind == .artist ? edition.artists.contains(tagID) : edition.groups.contains(tagID)
                if hasSubject {
                    owned.append(id)
                    if !edition.groups.isEmpty { withGroup.insert(id) }
                    let counterparts = kind == .artist ? edition.groups : edition.artists
                    for peer in counterparts where peers[peer] != nil { signed[peer, default: []].append(id) }
                }
                // An unsigned book belongs only to an association, never the artist overview.
                if edition.artists.isEmpty {
                    for group in edition.groups where artistCount[group] == 1 {
                        if kind == .artist, peers[group] != nil { associated[group, default: []].append(id) }
                        if kind == .group, group == tagID, let artist = peers.keys.first {
                            associated[artist, default: []].append(id)
                        }
                    }
                }
            }
            let scope = Set(owned).union(associated.values.joined())
            let books = try Self.creatorTopicBooks(db, ids: scope)
            let topics = try Self.editionTopics(db, subject: tagID)
            let labels = try Self.creatorTopicTags(db, ids: Set(peers.keys).union(topics.map(\.tag)), language: languageCode)
            let overview = books.slots(owned)

            func sections(for namespace: String) -> [CreatorTopicSection] {
                var tagged: Set<WorkTopicBookSlot.ID> = []
                var members: [Tag.DatabaseID: [LibraryBook.DatabaseID]] = [:]
                for topic in topics where labels[topic.tag]?.namespace == namespace {
                    guard let slot = books.slotID(topic.edition) else { continue }
                    tagged.insert(slot)
                    members[topic.tag, default: []].append(topic.edition)
                }
                var result = members.compactMap { tagID, ids -> CreatorTopicSection? in
                    guard let tag = labels[tagID] else { return nil }
                    return CreatorTopicSection(tag: tag, signed: books.slots(ids), associated: [], inferred: false)
                }.sorted(by: Self.creatorSectionOrder)
                let untagged = overview.filter { !tagged.contains($0.id) }
                if !untagged.isEmpty {
                    result.append(CreatorTopicSection(tag: nil, signed: untagged, associated: [], inferred: false))
                }
                return result
            }

            var counterparts = peers.compactMap { peer, evidence -> CreatorTopicSection? in
                guard let tag = labels[peer] else { return nil }
                let signedSlots = books.slots(signed[peer, default: []])
                let signedIDs = Set(signedSlots.map(\.id))
                let associatedSlots = books.slots(associated[peer, default: []]).filter { !signedIDs.contains($0.id) }
                return CreatorTopicSection(tag: tag, signed: signedSlots, associated: associatedSlots,
                                           inferred: evidence.inferred, supportingEditionIDs: evidence.editions)
            }.sorted(by: Self.creatorSectionOrder)
            if kind == .artist {
                let tagged = Set(withGroup.compactMap(books.slotID))
                let untagged = overview.filter { !tagged.contains($0.id) }
                if !untagged.isEmpty {
                    counterparts.append(CreatorTopicSection(tag: nil, signed: untagged, associated: [], inferred: false))
                }
            }
            return CreatorTopicDetail(subject: subject, overview: overview,
                                      works: sections(for: "parody"),
                                      characters: sections(for: "character"),
                                      groups: kind == .artist ? counterparts : [],
                                      artists: kind == .group ? counterparts : [])
        }
    }

    private static func creatorSectionOrder(_ lhs: CreatorTopicSection, _ rhs: CreatorTopicSection) -> Bool {
        guard let left = lhs.tag else { return false }
        guard let right = rhs.tag else { return true }
        let order = left.displayText.localizedCaseInsensitiveCompare(right.displayText)
        return order == .orderedSame ? left.id < right.id : order == .orderedAscending
    }

    private static func editionCredits(_ db: Database) throws -> [LibraryBook.DatabaseID: EditionCreatorCredits] {
        let cursor = try Row.fetchCursor(db, sql: """
            SELECT bt.book_id, t.id, t.namespace FROM tags AS t
            JOIN book_tags AS bt ON bt.tag_id = t.id
            JOIN library_books AS b ON b.id = bt.book_id
            WHERE t.namespace IN ('artist', 'group') AND b.is_user_hidden = 0
            """)
        var result: [LibraryBook.DatabaseID: EditionCreatorCredits] = [:]
        while let row = try cursor.next() {
            let book: LibraryBook.DatabaseID = row["book_id"]
            let tag: Tag.DatabaseID = row["id"]
            if row["namespace"] as String == "artist" {
                result[book, default: .init()].artists.insert(tag)
            } else {
                result[book, default: .init()].groups.insert(tag)
            }
        }
        return result
    }

    private static func editionTopics(_ db: Database, subject: Tag.DatabaseID) throws
        -> [(edition: LibraryBook.DatabaseID, tag: Tag.DatabaseID)] {
        try Row.fetchAll(db, sql: """
            SELECT topic.book_id, topic.tag_id
            FROM book_tags AS credit
            JOIN book_tags AS topic ON topic.book_id = credit.book_id
            JOIN tags AS t ON t.id = topic.tag_id
            JOIN library_books AS b ON b.id = credit.book_id
            WHERE credit.tag_id = ? AND t.namespace IN ('parody', 'character') AND b.is_user_hidden = 0
            """, arguments: [subject]).map { ($0["book_id"], $0["tag_id"]) }
    }

    private struct CreatorBooks {
        var editions: [LibraryBook.DatabaseID: LibraryBook] = [:]
        var primaries: [BookVersionGroup.DatabaseID: LibraryBook] = [:]

        func slotID(_ id: LibraryBook.DatabaseID) -> WorkTopicBookSlot.ID? {
            editions[id].map(WorkTopicBookSlot.ID.init)
        }

        func slots(_ ids: [LibraryBook.DatabaseID]) -> [WorkTopicBookSlot] {
            WorkTopicBookSlot.fold(ids.compactMap { editions[$0] }, claims: [:], primaries: primaries,
                                   fallbackOrder: WorkTopicBookSlot.precedes)
                .sorted { WorkTopicBookSlot.precedes($0.book, $1.book) }
        }
    }

    private static func creatorTopicBooks(_ db: Database, ids: Set<LibraryBook.DatabaseID>) throws -> CreatorBooks {
        var result = CreatorBooks()
        let selected = Array(ids)
        for start in stride(from: 0, to: selected.count, by: 512) {
            let batch = selected[start..<min(start + 512, selected.count)]
            let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
            let rows = try Row.fetchCursor(db, sql: """
                WITH matched AS (SELECT * FROM library_books WHERE id IN (\(placeholders)))
                SELECT * FROM matched
                UNION ALL
                SELECT b.* FROM library_books AS b WHERE b.is_primary_version = 1
                  AND b.version_group_id IN (SELECT version_group_id FROM matched)
                  AND b.id NOT IN (SELECT id FROM matched)
                """, arguments: StatementArguments(batch))
            while let row = try rows.next() {
                let book = SQLiteLibraryBookRepository.book(from: row)
                if let id = book.databaseID, ids.contains(id) { result.editions[id] = book }
                if book.isPrimaryVersion, let group = book.versionGroupID { result.primaries[group] = book }
            }
        }
        return result
    }

    private static func creatorTopicTags(_ db: Database, ids: Set<Tag.DatabaseID>, language: String?) throws
        -> [Tag.DatabaseID: TagDisplaySummary] {
        var result: [Tag.DatabaseID: TagDisplaySummary] = [:]
        let selected = Array(ids)
        for start in stride(from: 0, to: selected.count, by: 512) {
            let batch = selected[start..<min(start + 512, selected.count)]
            let placeholders = Array(repeating: "?", count: batch.count).joined(separator: ",")
            let sql = tagSummarySQL(includesTranslations: language != nil, predicate: "tags.id IN (\(placeholders))")
            var arguments = StatementArguments()
            if let language { arguments += [language] }
            arguments += StatementArguments(batch)
            for row in try Row.fetchAll(db, sql: sql, arguments: arguments) {
                let tag = displaySummary(row: row, prefix: "")
                result[tag.id] = tag
            }
        }
        return result
    }
}
