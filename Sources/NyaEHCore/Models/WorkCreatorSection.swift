import Foundation

enum WorkCreatorKind: String, CaseIterable, Sendable {
    case artist, group

    var untaggedTitle: L10nKey { self == .artist ? .unifiedUntaggedArtist : .unifiedUntaggedGroup }
}

struct WorkCreatorTag: Hashable, Sendable {
    let id: Tag.DatabaseID
    let kind: WorkCreatorKind
    let name: String
    let rawValue: String
    let displayName: String
}

struct WorkCreatorSection: Identifiable, Equatable, Sendable {
    enum ID: Hashable, Sendable {
        case tag(Tag.DatabaseID)
        case untagged
    }

    let tag: WorkCreatorTag?
    var slots: [WorkTopicBookSlot]
    var id: ID { tag.map { .tag($0.id) } ?? .untagged }

    var searchTag: TagDisplaySummary? {
        guard let tag else { return nil }
        return TagDisplaySummary(id: tag.id, namespace: tag.kind.rawValue, name: tag.name,
                                 rawValue: tag.rawValue, displayName: tag.displayName, count: slots.count)
    }

    static func project(editions: some Sequence<LibraryBook>, tags: [LibraryBook.DatabaseID: [WorkCreatorTag]],
                        slots: [WorkTopicBookSlot]) -> [WorkCreatorKind: [Self]] {
        // Only editions tagged with this work contribute names. A displayed primary can belong to another work.
        var bySlot: [WorkTopicBookSlot.ID: Set<WorkCreatorTag>] = [:]
        for edition in editions {
            guard let id = edition.databaseID, let names = tags[id] else { continue }
            bySlot[.init(edition), default: []].formUnion(names)
        }
        var result: [WorkCreatorKind: [Self]] = [:]
        for kind in WorkCreatorKind.allCases {
            var named: [WorkCreatorTag: [WorkTopicBookSlot]] = [:]
            var untagged: [WorkTopicBookSlot] = []
            for slot in slots {
                let names = bySlot[slot.id, default: []].filter { $0.kind == kind }
                if names.isEmpty { untagged.append(slot) }
                for name in names { named[name, default: []].append(slot) }
            }
            let sorted = named.keys.sorted { lhs, rhs in
                let order = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
                return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
            }
            var sections = sorted.map { Self(tag: $0, slots: named[$0, default: []]) }
            if !untagged.isEmpty { sections.append(Self(tag: nil, slots: untagged)) }
            result[kind] = sections
        }
        return result
    }
}
