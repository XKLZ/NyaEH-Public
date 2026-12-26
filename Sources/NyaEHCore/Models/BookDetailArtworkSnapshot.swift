import Foundation

/// The tags, profiles and resolved claims all refer to the same edition and SQLite snapshot.
struct BookDetailArtworkSnapshot: Sendable {
    struct Character: Identifiable, Sendable {
        let tag: TagDisplaySummary
        let claim: WorkCharacterClaim?
        var id: Tag.DatabaseID { tag.id }
    }

    struct Work: Identifiable, Sendable {
        let tag: TagDisplaySummary
        let characters: [Character]
        var id: Tag.DatabaseID { tag.id }
        var hasArtwork: Bool {
            tag.visualProfile?.foregroundAssetPath != nil ||
            tag.visualProfile?.backgroundAssetPath != nil ||
            characters.contains { $0.tag.visualProfile?.foregroundAssetPath != nil }
        }
    }

    let bookID: LibraryBook.ID
    let tags: [TagDisplaySummary]
    let works: [Work]
    let unmatched: [Character]

    init(bookID: LibraryBook.ID, tags: [TagDisplaySummary], claims: [WorkCharacterPair: WorkCharacterClaim] = [:]) {
        self.bookID = bookID
        self.tags = tags
        let workTags = tags.filter { $0.namespace == "parody" }
        let workIDs = Set(workTags.map(\.id))
        let byCharacter = Dictionary(grouping: claims.keys.filter { workIDs.contains($0.workID) }, by: \.characterID)
        var assigned: [Tag.DatabaseID: [Character]] = [:]
        var unresolved: [Character] = []
        for tag in tags where tag.namespace == "character" {
            if let options = byCharacter[tag.id], options.count == 1, let pair = options.first {
                assigned[pair.workID, default: []].append(Character(tag: tag, claim: claims[pair]))
            } else {
                unresolved.append(Character(tag: tag, claim: nil))
            }
        }
        works = workTags.map { Work(tag: $0, characters: assigned[$0.id] ?? []) }
        unmatched = unresolved
    }
}
