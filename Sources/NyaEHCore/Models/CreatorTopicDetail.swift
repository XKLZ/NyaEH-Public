import Foundation

struct CreatorTopicSection: Identifiable, Equatable, Sendable {
    let tag: TagDisplaySummary?
    let slots: [WorkTopicBookSlot]
    var id: WorkCreatorSection.ID { tag.map { .tag($0.id) } ?? .untagged }
    var title: String? { tag?.displayText }
}

struct CreatorCounterpart: Identifiable, Equatable, Sendable {
    let tag: TagDisplaySummary
    let evidence: CreatorRelation.Evidence
    var id: Tag.DatabaseID { tag.id }
}

struct CreatorTopicDetail: Equatable, Sendable {
    let subject: TagDisplaySummary
    let overview: [WorkTopicBookSlot]
    let works: [CreatorTopicSection]
    let characters: [CreatorTopicSection]
    let counterparts: [CreatorCounterpart]
}

/// Credits from one physical edition. A version group's union is never evidence of a relationship.
struct EditionCreatorCredits {
    var artists: Set<Tag.DatabaseID> = []
    var groups: Set<Tag.DatabaseID> = []
}

struct CreatorRelation: Hashable, Sendable {
    let artist: Tag.DatabaseID
    let group: Tag.DatabaseID

    struct Evidence: Equatable, Sendable {
        let inferred: Bool
        var editions: Set<LibraryBook.DatabaseID>
        var manual = false
    }

    static func resolve(_ editions: [LibraryBook.DatabaseID: EditionCreatorCredits],
                        decisions: [Self: WorkCharacterManualDecision] = [:]) -> [Self: Evidence] {
        var conflicts: [Int64: Set<Self>] = [:]
        return resolve(editions, decisions: decisions, conflicts: &conflicts)
    }

    static func resolve(_ editions: [Int64: EditionCreatorCredits], decisions: [Self: WorkCharacterManualDecision],
                        conflicts: inout [Int64: Set<Self>]) -> [Self: Evidence] {
        var result: [Self: Evidence] = [:]
        var directGroups: [Tag.DatabaseID: Set<Tag.DatabaseID>] = [:]
        var directArtists: [Tag.DatabaseID: Set<Tag.DatabaseID>] = [:]
        for (pair, value) in decisions where value == .confirmed {
            result[pair] = Evidence(inferred: false, editions: [], manual: true)
            directGroups[pair.artist, default: []].insert(pair.group)
            directArtists[pair.group, default: []].insert(pair.artist)
        }
        for (id, credits) in editions {
            guard credits.artists.count == 1, credits.groups.count == 1,
                  let artist = credits.artists.first, let group = credits.groups.first else { continue }
            let pair = Self(artist: artist, group: group)
            guard decisions[pair] != .excluded else { continue }
            result[pair, default: Evidence(inferred: false, editions: [])].editions.insert(id)
            directGroups[artist, default: []].insert(group)
            directArtists[group, default: []].insert(artist)
        }

        // Freeze the direct evidence before proposing pairs, then reject conflicting
        // proposals together. Neither iteration order nor a newly inferred pair can supply an anchor.
        var proposals: [Self: Set<LibraryBook.DatabaseID>] = [:]
        var proposedGroups: [Tag.DatabaseID: Set<Tag.DatabaseID>] = [:]
        var proposedArtists: [Tag.DatabaseID: Set<Tag.DatabaseID>] = [:]
        for (id, credits) in editions where credits.artists.count > 1 && credits.artists.count == credits.groups.count {
            var usedGroups: Set<Tag.DatabaseID> = []
            var unmatched = credits.artists
            var ambiguous = false
            for artist in credits.artists {
                let matches = directGroups[artist, default: []].intersection(credits.groups)
                if matches.isEmpty { continue }
                guard matches.count == 1, let group = matches.first, usedGroups.insert(group).inserted else {
                    ambiguous = true
                    break
                }
                unmatched.remove(artist)
            }
            guard !ambiguous, unmatched.count == 1, let artist = unmatched.first,
                  let group = credits.groups.subtracting(usedGroups).first,
                  directGroups[artist] == nil, directArtists[group] == nil else { continue }
            let pair = Self(artist: artist, group: group)
            guard decisions[pair] != .excluded else { continue }
            proposals[pair, default: []].insert(id)
            proposedGroups[artist, default: []].insert(group)
            proposedArtists[group, default: []].insert(artist)
        }
        for (pair, sources) in proposals {
            guard proposedGroups[pair.artist]?.count == 1 && proposedArtists[pair.group]?.count == 1 else {
                for id in sources { conflicts[id, default: []].insert(pair) }
                continue
            }
            result[pair] = Evidence(inferred: true, editions: sources)
        }
        return result
    }
}
