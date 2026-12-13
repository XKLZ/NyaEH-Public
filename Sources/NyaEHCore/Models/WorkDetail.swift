// 本文件定义 WorkDetail 领域模型，是数据库、服务层和 SwiftUI 视图之间传递业务状态的结构。

import Foundation

struct WorkDetail: Equatable, Sendable {
    var work: TagDisplaySummary
    var additionalCharacters: [TagDisplaySummary] = []
    var hasCharacterIndexRelations: Bool
    private var primaryVersions: [BookVersionGroup.DatabaseID: LibraryBook]
    private let creatorTags: [LibraryBook.DatabaseID: [WorkCreatorTag]]
    private var overview: Overview

    var sections: [WorkCharacterBookSection] {
        get { overview.sections }
        set { overview = Overview(sections: newValue, primaryVersions: primaryVersions, creatorTags: creatorTags) }
    }

    init(work: TagDisplaySummary, sections: [WorkCharacterBookSection], hasCharacterIndexRelations: Bool = true,
         primaryVersions: [BookVersionGroup.DatabaseID: LibraryBook] = [:],
         creatorTags: [LibraryBook.DatabaseID: [WorkCreatorTag]] = [:]) {
        self.work = work
        self.hasCharacterIndexRelations = hasCharacterIndexRelations
        self.primaryVersions = primaryVersions
        self.creatorTags = creatorTags
        overview = Overview(sections: sections, primaryVersions: primaryVersions, creatorTags: creatorTags)
    }

    var totalBookCount: Int { overview.totalBookCount }
    var overviewSlots: [WorkTopicBookSlot] { overview.slots }
    var characterCount: Int { overview.characters.count }
    var characters: [TagDisplaySummary] { overview.characters }
    var unclassifiedBooks: [LibraryBook] { overview.unclassifiedIndex.map { overview.sections[$0].books } ?? [] }

    func section(for characterID: Tag.DatabaseID) -> WorkCharacterBookSection? {
        overview.characterIndices[characterID].map { overview.sections[$0] }
    }

    func creatorSections(for kind: WorkCreatorKind) -> [WorkCreatorSection] { overview.creators[kind] ?? [] }

    /// Reproject only topics containing a changed edition or one of its version groups.
    mutating func updateVersions(_ changes: [LibraryBook.ID: LibraryBook]) -> Bool {
        guard changes.values.contains(where: { book in
            overview.bookIDs.contains(book.id) || book.versionGroupID.map(overview.groupIDs.contains) == true
        }) else { return false }

        var updatedSections = sections
        WorkTopicBookSlot.apply(changes, to: &updatedSections, primaries: &primaryVersions)
        sections = updatedSections
        return true
    }

    private struct Overview: Equatable, Sendable {
        var sections: [WorkCharacterBookSection]
        let creators: [WorkCreatorKind: [WorkCreatorSection]]
        let totalBookCount: Int
        let slots: [WorkTopicBookSlot]
        var bookIDs: Set<LibraryBook.ID>
        var groupIDs: Set<BookVersionGroup.DatabaseID> = []
        var characters: [TagDisplaySummary] = []
        var characterIndices: [Tag.DatabaseID: Int] = [:]
        var unclassifiedIndex: Int?

        init(sections: [WorkCharacterBookSection], primaryVersions: [BookVersionGroup.DatabaseID: LibraryBook],
             creatorTags: [LibraryBook.DatabaseID: [WorkCreatorTag]]) {
            self.sections = sections
            bookIDs = Set(primaryVersions.values.map(\.id))
            var primaries = primaryVersions
            var editions: [LibraryBook.ID: LibraryBook] = [:]
            for section in sections {
                for book in section.books {
                    bookIDs.insert(book.id)
                    editions[book.id] = book
                    if let group = book.versionGroupID {
                        groupIDs.insert(group)
                        if book.isPrimaryVersion { primaries[group] = book }
                    }
                }
            }
            // Character order can change after tagging a book. Choose fallback editions in
            // overview order and sort the representatives actually displayed.
            slots = WorkTopicBookSlot.fold(Array(editions.values), claims: [:], primaries: primaries,
                                           fallbackOrder: WorkTopicBookSlot.precedes)
                .sorted { WorkTopicBookSlot.precedes($0.book, $1.book) }
            creators = WorkCreatorSection.project(editions: editions.values, tags: creatorTags, slots: slots)
            var logicalIDs: Set<WorkTopicBookSlot.ID> = []
            for (i, section) in sections.enumerated() {
                if let character = section.character {
                    let slots = WorkTopicBookSlot.fold(section.books, claims: section.claimsByBookID, primaries: primaries)
                    self.sections[i].slots = slots
                    guard !slots.isEmpty else { continue }
                    characters.append(character)
                    characterIndices[character.id] = i
                    logicalIDs.formUnion(slots.lazy.map(\.id))
                } else {
                    unclassifiedIndex = i
                    logicalIDs.formUnion(section.books.lazy.map(WorkTopicBookSlot.ID.init))
                }
            }
            totalBookCount = logicalIDs.count
        }
    }
}

struct WorkTopicBookSlot: Identifiable, Equatable, Sendable {
    enum ID: Hashable, Sendable {
        case versionGroup(BookVersionGroup.DatabaseID)
        case book(LibraryBook.ID)

        init(_ book: LibraryBook) {
            self = book.versionGroupID.map(Self.versionGroup) ?? .book(book.id)
        }
    }

    let id: ID
    let book: LibraryBook
    let claim: WorkCharacterClaim?

    fileprivate static func apply<Section: TopicEditionSection>(_ changes: [LibraryBook.ID: LibraryBook],
                                                               to sections: inout [Section],
                                                               primaries: inout [BookVersionGroup.DatabaseID: LibraryBook]) {
        for i in sections.indices {
            for j in sections[i].books.indices {
                if let updated = changes[sections[i].books[j].id] {
                    sections[i].books[j] = updated
                }
            }
        }
        let groups = Set(sections.flatMap { $0.books.compactMap(\.versionGroupID) })
        primaries = primaries.filter { groups.contains($0.key) && changes[$0.value.id] == nil }
        for book in changes.values where book.isPrimaryVersion {
            if let group = book.versionGroupID, groups.contains(group) { primaries[group] = book }
        }
    }

    static func precedes(_ lhs: LibraryBook, _ rhs: LibraryBook) -> Bool {
        if lhs.date != rhs.date { return lhs.date > rhs.date }
        if lhs.title != rhs.title { return lhs.title < rhs.title }
        if let left = lhs.databaseID, let right = rhs.databaseID { return left < right }
        if (lhs.databaseID == nil) != (rhs.databaseID == nil) { return lhs.databaseID != nil }
        return lhs.id < rhs.id
    }

    static func fold(_ books: [LibraryBook], claims: [LibraryBook.DatabaseID: WorkCharacterClaim],
                     primaries: [BookVersionGroup.DatabaseID: LibraryBook],
                     fallbackOrder: ((LibraryBook, LibraryBook) -> Bool)? = nil) -> [Self] {
        let matches = Dictionary(grouping: books, by: ID.init)
        var seen: Set<ID> = []
        var slots: [Self] = []
        for book in books {
            let id = ID(book)
            guard seen.insert(id).inserted, let editions = matches[id] else { continue }
            let primary = book.versionGroupID.flatMap { primaries[$0] }
            let visibleEditions = editions.lazy.filter { !$0.isUserHidden }
            let representative: LibraryBook?
            if let primary, !primary.isUserHidden {
                representative = primary
            } else if let fallbackOrder {
                representative = visibleEditions.min(by: fallbackOrder)
            } else {
                representative = visibleEditions.first
            }
            guard let representative else { continue }
            let evidence = editions.compactMap { edition in edition.databaseID.flatMap { claims[$0] } }
            slots.append(Self(id: id, book: representative, claim: evidence.first { $0.source != .automatic } ?? evidence.first))
        }
        return slots
    }
}

private protocol TopicEditionSection { var books: [LibraryBook] { get set } }

struct WorkCharacterBookSection: TopicEditionSection, Identifiable, Equatable, Sendable {
    var character: TagDisplaySummary?
    // Original, individually classified editions. These remain the source for claims and the unclassified list.
    var books: [LibraryBook]
    var claimsByBookID: [LibraryBook.DatabaseID: WorkCharacterClaim] = [:]
    fileprivate(set) var slots: [WorkTopicBookSlot] = []

    var id: String {
        character.map { "character.\($0.id)" } ?? "character.untagged"
    }

    var bookCount: Int { character == nil ? books.count : slots.count }
}

struct CharacterDetail: Equatable, Sendable {
    var character: TagDisplaySummary
    var additionalWorks: [TagDisplaySummary] = []
    private var editions: [CharacterWorkBookSection]
    private var primaryVersions: [BookVersionGroup.DatabaseID: LibraryBook]
    private(set) var sections: [CharacterWorkBookSection] = []
    private(set) var totalBookCount = 0
    private(set) var workCount = 0

    init(character: TagDisplaySummary, sections: [CharacterWorkBookSection],
         primaryVersions: [BookVersionGroup.DatabaseID: LibraryBook] = [:]) {
        self.character = character
        self.editions = sections
        self.primaryVersions = primaryVersions
        project()
    }

    private mutating func project() {
        var primaries = primaryVersions
        for section in editions {
            for book in section.books where book.isPrimaryVersion {
                if let group = book.versionGroupID { primaries[group] = book }
            }
        }
        sections = editions.compactMap { section in
            var section = section
            section.slots = WorkTopicBookSlot.fold(section.books, claims: section.claimsByBookID, primaries: primaries)
            return section.slots.isEmpty ? nil : section
        }
        totalBookCount = Set(sections.flatMap { $0.slots.map(\.id) }).count
        workCount = sections.count { $0.work != nil }
    }

    mutating func updateVisualProfile(_ profile: TagVisualProfile) {
        if character.id == profile.tagID { character.visualProfile = profile }
        for i in editions.indices where editions[i].work?.id == profile.tagID { editions[i].work?.visualProfile = profile }
        for i in sections.indices where sections[i].work?.id == profile.tagID { sections[i].work?.visualProfile = profile }
    }

    mutating func updateVersions(_ changes: [LibraryBook.ID: LibraryBook]) -> Bool {
        let groups = Set(changes.values.compactMap(\.versionGroupID))
        guard editions.contains(where: { section in section.books.contains { book in
            changes[book.id] != nil || book.versionGroupID.map(groups.contains) == true
        } }) || primaryVersions.values.contains(where: { changes[$0.id] != nil }) else { return false }
        WorkTopicBookSlot.apply(changes, to: &editions, primaries: &primaryVersions)
        project()
        return true
    }
}

struct CharacterWorkBookSection: TopicEditionSection, Identifiable, Equatable, Sendable {
    var work: TagDisplaySummary?
    var books: [LibraryBook]
    var claimsByBookID: [LibraryBook.DatabaseID: WorkCharacterClaim] = [:]

    fileprivate(set) var slots: [WorkTopicBookSlot] = []

    var id: String {
        work.map { "work.\($0.id)" } ?? "work.untagged"
    }

    var bookCount: Int { slots.count }
}
