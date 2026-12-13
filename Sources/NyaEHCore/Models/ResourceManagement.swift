import Foundation

extension TagDisplaySummary {
    var effectiveIntro: String? {
        for source in [visualProfile?.customIntro, translationIntro] {
            if let text = source?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
        }
        return nil
    }
}

enum ResourceSection: String, CaseIterable, Hashable, Sendable {
    case works, characters
    var namespace: String { self == .works ? "parody" : "character" }
}

enum ResourceFilter: String, CaseIterable, Hashable, Sendable {
    case all, complete, customized, missingLogo, missingBackground, missingPortrait, missingIntro, noCustomIntro, broken
}

enum ResourceSort: String, CaseIterable, Hashable, Sendable {
    case name, count, completeness, modified
}

enum ResourceImageChange: Equatable, Sendable {
    case unchanged, remove, replace(Data)
}

/// tag is the last committed snapshot, including its optimistic concurrency token.
/// The profile holds editable metadata. Image bytes are normalized once per drop.
struct ResourceDraft: Equatable, Sendable {
    var tag: TagDisplaySummary
    var profile: TagVisualProfile
    var foreground: ResourceImageChange = .unchanged
    var background: ResourceImageChange = .unchanged

    init(tag: TagDisplaySummary) {
        self.tag = tag
        profile = tag.visualProfile ?? .empty(tagID: tag.id)
    }

    var isDirty: Bool {
        if foreground != .unchanged || background != .unchanged { return true }
        if let original = tag.visualProfile { return original != profile }
        let initial = TagVisualProfile(tagID: tag.id, createdAt: profile.createdAt, updatedAt: profile.updatedAt)
        return profile != initial
    }

    mutating func setImage(_ change: ResourceImageChange, kind: TagVisualDropImportKind) {
        switch kind {
        case .foreground:
            foreground = change
            profile.foregroundScale = 1
            profile.foregroundOffsetX = 0
            profile.foregroundOffsetY = 0
        case .background:
            background = change
            profile.backgroundScale = 1
            profile.backgroundOffsetX = 0
            profile.backgroundOffsetY = 0
        }
    }
}

enum ResourceImageState: Equatable, Sendable { case missing, ready, broken }

struct ResourceRow: Identifiable, Equatable, Sendable {
    var tag: TagDisplaySummary
    var id: Tag.DatabaseID { tag.id }
    var foreground: ResourceImageState
    var background: ResourceImageState
    var hasIntro: Bool { tag.effectiveIntro != nil }
    var isWork: Bool { tag.namespace == "parody" }
    var completeness: Int {
        (foreground == .ready ? 1 : 0) + (isWork && background == .ready ? 1 : 0) + (hasIntro ? 1 : 0)
    }
    var isComplete: Bool { completeness == (isWork ? 3 : 2) }
    var hasCustomIntro: Bool {
        tag.visualProfile?.customIntro?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    init(tag: TagDisplaySummary) {
        self.tag = tag
        foreground = tag.visualProfile?.foregroundAssetPath == nil ? .missing : .ready
        background = tag.visualProfile?.backgroundAssetPath == nil ? .missing : .ready
    }

    func matches(_ filter: ResourceFilter) -> Bool {
        switch filter {
        case .all: true
        case .complete: isComplete
        case .customized: foreground != .missing || background != .missing || hasCustomIntro ||
            tag.visualProfile?.backgroundColorSource == .manual
        case .missingLogo: isWork && foreground == .missing
        case .missingBackground: isWork && background == .missing
        case .missingPortrait: !isWork && foreground == .missing
        case .missingIntro: !hasIntro
        case .noCustomIntro: !hasCustomIntro
        case .broken: foreground == .broken || background == .broken
        }
    }
}

struct ResourceBrowseState: Equatable, Sendable {
    var query = ""
    var filter = ResourceFilter.all
    var sort = ResourceSort.count
    var ascending = false
    var selection: Tag.DatabaseID?

    func results(_ source: [ResourceRow]) -> [ResourceRow] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return source.filter {
            $0.matches(filter) && (text.isEmpty || $0.tag.rawValue.localizedStandardContains(text) ||
                $0.tag.displayText.localizedStandardContains(text) || $0.tag.name.localizedStandardContains(text))
        }.sorted { lhs, rhs in
            let order: ComparisonResult
            switch sort {
            case .name: order = lhs.tag.displayText.localizedStandardCompare(rhs.tag.displayText)
            case .count: order = lhs.tag.count.compareResourceValue(rhs.tag.count)
            case .completeness: order = lhs.completeness.compareResourceValue(rhs.completeness)
            case .modified:
                order = (lhs.tag.visualProfile?.updatedAt ?? 0).compareResourceValue(rhs.tag.visualProfile?.updatedAt ?? 0)
            }
            if order == .orderedSame { return lhs.id < rhs.id }
            return ascending ? order == .orderedAscending : order == .orderedDescending
        }
    }
}

private extension Comparable {
    func compareResourceValue(_ other: Self) -> ComparisonResult {
        self == other ? .orderedSame : (self < other ? .orderedAscending : .orderedDescending)
    }
}
