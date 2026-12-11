import Foundation

struct CreatorTopicFilter: Hashable {
    var page: UnifiedTopicSubpage = .overview
    var selection: WorkCreatorSection.ID?
    var associated = false
}

extension CreatorTopicDetail {
    var isGroup: Bool { subject.namespace == WorkCreatorKind.group.rawValue }

    var profilePages: [UnifiedTopicSubpage] { isGroup ? UnifiedTopicSubpage.groupPages : UnifiedTopicSubpage.artistPages }
    var counterpartPage: UnifiedTopicSubpage { isGroup ? .artist : .group }
    var knownCounterparts: [CreatorTopicSection] { (isGroup ? artists : groups).filter { $0.tag != nil } }

    func sections(on page: UnifiedTopicSubpage) -> [CreatorTopicSection] {
        switch page {
        case .overview: []
        case .work: works
        case .character: characters
        case .group, .artist:
            if page != counterpartPage { [] }
            else if knownCounterparts.count <= 1 { knownCounterparts }
            else { isGroup ? artists : groups }
        }
    }

    func section(for filter: CreatorTopicFilter) -> CreatorTopicSection? {
        guard let selection = filter.selection else { return nil }
        return sections(on: filter.page).first { $0.id == selection }
    }

    func resolved(_ requested: CreatorTopicFilter) -> CreatorTopicFilter {
        guard profilePages.contains(requested.page), requested.page != .overview else { return CreatorTopicFilter() }
        let match = section(for: requested)
        let selection = match?.id ?? sections(on: requested.page).first?.id
        return CreatorTopicFilter(page: requested.page, selection: selection,
                                  associated: requested.associated && match?.associated.isEmpty == false)
    }

    func slots(for filter: CreatorTopicFilter) -> [WorkTopicBookSlot] {
        if filter.page == .overview { return overview }
        guard let section = section(for: filter) else { return [] }
        return filter.associated ? section.associated : section.signed
    }
}

extension UnifiedTopicVisit {
    var bookOpenSource: BookOpenSource {
        if case .creator = entry { return .creatorDetail }
        return location?.characterID == nil ? .workDetail : .characterDetail
    }

    func applyCreator(_ detail: CreatorTopicDetail) {
        let filter: CreatorTopicFilter
        if case let .profile(id, current) = location, id == detail.subject.id { filter = current }
        else { filter = CreatorTopicFilter() }
        creatorDetail = detail
        selectFilter(filter, in: detail)
    }

    func selectFilter(_ filter: CreatorTopicFilter, in detail: CreatorTopicDetail) {
        let selection = detail.resolved(filter)
        savedFilters[selection.page] = selection
        location = .profile(detail.subject.id, selection)
    }

    func selectProfilePage(_ page: UnifiedTopicSubpage, in detail: CreatorTopicDetail) {
        selectFilter(savedFilters[page] ?? CreatorTopicFilter(page: page), in: detail)
    }
}
