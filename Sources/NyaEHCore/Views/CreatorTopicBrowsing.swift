import Foundation

struct CreatorTopicFilter: Hashable {
    var page: UnifiedTopicSubpage = .overview
    var selection: WorkCreatorSection.ID?
}

extension CreatorTopicDetail {
    var isGroup: Bool { subject.namespace == WorkCreatorKind.group.rawValue }

    var counterpartKind: WorkCreatorKind { isGroup ? .artist : .group }

    func showsCounterpartRow(at location: UnifiedTopicLocation) -> Bool {
        location == .profile(subject.id, CreatorTopicFilter()) && counterparts.count > 1
    }

    func sections(on page: UnifiedTopicSubpage) -> [CreatorTopicSection] {
        switch page {
        case .work: works
        case .character: characters
        case .overview, .group, .artist: []
        }
    }

    func section(for filter: CreatorTopicFilter) -> CreatorTopicSection? {
        guard let selection = filter.selection else { return nil }
        return sections(on: filter.page).first { $0.id == selection }
    }

    func resolved(_ requested: CreatorTopicFilter) -> CreatorTopicFilter {
        guard UnifiedTopicSubpage.creatorPages.contains(requested.page), requested.page != .overview else { return CreatorTopicFilter() }
        let match = section(for: requested)
        let selection = match?.id ?? sections(on: requested.page).first?.id
        return CreatorTopicFilter(page: requested.page, selection: selection)
    }

    func slots(for filter: CreatorTopicFilter) -> [WorkTopicBookSlot] {
        if filter.page == .overview { return overview }
        return section(for: filter)?.slots ?? []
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
        if let leadingCounterpartID, !detail.counterparts.contains(where: { $0.id == leadingCounterpartID }) {
            self.leadingCounterpartID = nil
        }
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
