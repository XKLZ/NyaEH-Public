// 本文件定义 LibraryDestination 领域模型，是数据库、服务层和 SwiftUI 视图之间传递业务状态的结构。

import Foundation
import CoreGraphics
import Observation

enum LibraryDestination: Hashable, Identifiable, Sendable {
    case home
    case search
    @available(*, deprecated, message: "Search is the user-facing library browser; keep only for internal programmatic access.")
    case library
    case tagCategory(TagCategory)
    case collection(LibraryFilter)
    case fileManagement
    case relationshipManagement
    case resourceManagement
    case favoriteManagement
    case collectionManagement
    case versionManagement
    case importLibrary
    case developmentTools

    var id: String {
        switch self {
        case .home:
            return "home"
        case .search:
            return "search"
        case .library:
            return "library"
        case .tagCategory(let category):
            return "tagCategory.\(category.id)"
        case .collection(let filter):
            return "collection.\(filter.id)"
        case .fileManagement:
            return "fileManagement"
        case .relationshipManagement: return "relationshipManagement"
        case .resourceManagement:
            return "resourceManagement"
        case .favoriteManagement:
            return "favoriteManagement"
        case .collectionManagement:
            return "collectionManagement"
        case .versionManagement:
            return "versionManagement"
        case .importLibrary:
            return "importLibrary"
        case .developmentTools:
            return "developmentTools"
        }
    }

    var coverPrivacyPage: CoverPrivacyPage? {
        switch self {
        case .relationshipManagement: .topic
        case .home: .home
        case .search: .search
        default: nil
        }
    }

    var sidebarDestination: LibraryDestination {
        self
    }
}

enum LibraryRoute: Hashable, Identifiable, Sendable {
    case relationships
    case management(BookDetailManagementVisit)

    var managementVisit: BookDetailManagementVisit? {
        if case let .management(visit) = self { return visit }
        return nil
    }
    case collectionDetail(BookCollection.ID)
    case workDetail(Tag.DatabaseID)
    case characterDetail(Tag.DatabaseID)
    case creatorDetail(WorkCreatorKind, Tag.DatabaseID)
    case bookDetail(LibraryBook.ID)

    var id: String {
        switch self {
        case .management(let visit): return "management.\(visit.id)"
        case .relationships: return "relationships"
        case .collectionDetail(let collectionID):
            return "collection.\(collectionID)"
        case .workDetail(let tagID):
            return "work.\(tagID)"
        case .creatorDetail(let kind, let tagID):
            return "\(kind.rawValue).\(tagID)"
        case .characterDetail(let tagID):
            return "character.\(tagID)"
        case .bookDetail(let bookID):
            return "book.\(bookID)"
        }
    }
}

extension LibraryRoute {
    var coverPrivacyPage: CoverPrivacyPage? {
        switch self {
        case .management(let visit): visit.destination.coverPrivacyPage
        case .bookDetail, .collectionDetail: nil
        case .workDetail, .characterDetail, .creatorDetail, .relationships: .topic
        }
    }
}

enum LibraryNavigationPathReducer {
    static func pathAfterSelectingBaseDestination() -> [LibraryRoute] {
        []
    }

    static func pathAfterGoingBack(from path: [LibraryRoute]) -> [LibraryRoute] {
        guard !path.isEmpty else {
            return path
        }
        return Array(path.dropLast())
    }

    static func pathAfterOpeningTopic(_ route: LibraryRoute, currentPath: [LibraryRoute]) -> [LibraryRoute] {
        switch route {
        case .creatorDetail:
            return pathKeepingSource(route, in: currentPath)
        case .workDetail, .characterDetail:
            return topicPath(appending: route, to: currentPath)
        case .bookDetail, .collectionDetail, .relationships, .management:
            return currentPath
        }
    }

    /// Creator links can be followed from a book as well as from another topic.
    /// Returning to a route already in the stack also keeps layer identities unique.
    private static func pathKeepingSource(_ route: LibraryRoute, in path: [LibraryRoute]) -> [LibraryRoute] {
        if path.contains(where: { $0.managementVisit != nil }) { return pathAfterAppending(route, currentPath: path) }
        if let index = path.firstIndex(of: route) { return Array(path[...index]) }
        return path + [route]
    }

    private static func topicPath(appending route: LibraryRoute, to path: [LibraryRoute]) -> [LibraryRoute] {
        guard path.last != route else { return path }
        if path.dropLast().last == route {
            return Array(path.dropLast())
        }
        if path.contains(where: { $0.managementVisit != nil }) { return path + [route] }
        return Array(path.suffix(1)) + [route]
    }

    static func pathAfterOpeningBook(
        _ bookID: LibraryBook.ID,
        source: BookOpenSource,
        currentPath: [LibraryRoute]
    ) -> [LibraryRoute] {
        let route = LibraryRoute.bookDetail(bookID)

        switch source {
        case .bookDetail:
            guard case .bookDetail = currentPath.last, currentPath.last != route else { return currentPath }
            return Array(currentPath.dropLast()) + [route]
        case .creatorDetail:
            return pathKeepingSource(route, in: currentPath)
        case .workDetail, .characterDetail, .collectionDetail:
            return pathAfterAppending(route, currentPath: currentPath)
        case .management where currentPath.last?.managementVisit != nil:
            return currentPath + [route]
        case .home, .search, .library, .management:
            return [route]
        }
    }

    private static func pathAfterAppending(_ route: LibraryRoute, currentPath: [LibraryRoute]) -> [LibraryRoute] {
        guard currentPath.last != route else {
            return currentPath
        }
        return currentPath + [route]
    }

}

enum TagOpenDestination: Equatable {
    case search
    case workDetail
    case characterDetail
    case creatorDetail(WorkCreatorKind)
}

enum TagOpenDestinationResolver {
    static func destination(for tag: TagDisplaySummary) -> TagOpenDestination {
        if let kind = WorkCreatorKind(rawValue: tag.namespace) { return .creatorDetail(kind) }
        if tag.namespace == "character" {
            return .characterDetail
        }
        guard tag.namespace == "parody" else {
            return .search
        }

        return isOriginalWorkTag(tag) ? .search : .workDetail
    }

    private static func isOriginalWorkTag(_ tag: TagDisplaySummary) -> Bool {
        let normalizedName = tag.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedRawValue = tag.rawValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return normalizedName == "original"
            || normalizedName == "origin"
            || normalizedRawValue == "parody:original"
            || normalizedRawValue == "parody:origin"
    }
}

enum LibraryRouteTransitionStyle: Equatable {
    case identity
    case trailingMoveOpacity
}

enum LibraryRouteLayerState: Equatable {
    case active
    case transitionBacking
    case frozen
}

enum LibraryRouteContentWeight: Equatable {
    case full
    case frozenPlaceholder
}

enum LibraryRouteFrozenContentPolicy: Equatable {
    case placeholderOnly
}

enum LibraryRouteBackingActivationAnimationPolicy: Equatable {
    case disabledAnimation
}

enum WorkDetailScrollLifecycleEvent: Equatable {
    case routeFrozenThenRestored
    case baseDestinationChanged
    case bookDetailReplacement
}

enum WorkDetailScrollRestorationPolicy {
    static let restorationAnimationPolicy: LibraryRouteBackingActivationAnimationPolicy = .disabledAnimation

    static func shouldPreserveScrollOffset(for event: WorkDetailScrollLifecycleEvent) -> Bool {
        switch event {
        case .routeFrozenThenRestored, .bookDetailReplacement:
            return true
        case .baseDestinationChanged:
            return false
        }
    }

    static func clampedOffset(_ offset: CGFloat, documentHeight: CGFloat, viewportHeight: CGFloat) -> CGFloat {
        min(max(offset, 0), max(documentHeight - viewportHeight, 0))
    }
}

enum WorkDetailRouteScrollCachePolicy {
    static func cacheAfterBaseDestinationChange(_ cache: [LibraryRoute.ID: CGFloat]) -> [LibraryRoute.ID: CGFloat] {
        [:]
    }

    static func cacheAfterPathChange(
        _ cache: [LibraryRoute.ID: CGFloat],
        oldPath: [LibraryRoute],
        newPath: [LibraryRoute]
    ) -> [LibraryRoute.ID: CGFloat] {
        let newRouteIDs = Set(newPath.map(\.id))
        let removedWorkRouteIDs = Set(oldPath.map(\.id))
            .subtracting(newRouteIDs)
            .filter { $0.hasPrefix("work.") || $0.hasPrefix("character.") }

        guard !removedWorkRouteIDs.isEmpty else {
            return cache
        }
        return cache.filter { !removedWorkRouteIDs.contains($0.key) }
    }
}

enum WorkTopicSelection: Equatable {
    case character(Tag.DatabaseID)
    case unclassified

    static func resolved(_ previous: Self?, in detail: WorkDetail) -> Self? {
        switch previous {
        case let .character(id) where detail.section(for: id) != nil: return previous
        case .unclassified where !detail.unclassifiedBooks.isEmpty: return previous
        default:
            if let first = detail.characters.first { return .character(first.id) }
            return detail.unclassifiedBooks.isEmpty ? nil : .unclassified
        }
    }
}

@MainActor final class WorkTopicScrollMemory {
    var offset: CGFloat = 0
    var reflowKey: TopicShelfLayout.ReflowKey?
    var firstSlot: WorkTopicBookSlot.ID?

    func restoredOffset(in layout: TopicShelfLayout, slots: [WorkTopicBookSlot], limit: CGFloat) -> CGFloat {
        if let reflowKey, reflowKey != layout.reflowKey, let firstSlot,
           let index = slots.firstIndex(where: { $0.id == firstSlot }) {
            return min(limit, CGFloat(layout.column(containing: index)) * layout.stride)
        }
        return min(limit, offset)
    }
}

// A route owns this transient state until it is popped. Raw scroll offsets do not invalidate its views.
@MainActor @Observable class TopicBrowsingState {
    // nil is a new visit. Zero is an intentional return to the expanded introduction.
    @ObservationIgnored var verticalOffset: CGFloat?
    @ObservationIgnored private var shelves: [Tag.DatabaseID?: WorkTopicScrollMemory] = [:]

    struct ScrollAdjustment: Equatable {
        let id = UUID()
        let offset: CGFloat
    }
    var scrollAdjustment: ScrollAdjustment?
    func resetShelves() { shelves.removeAll() }

    func shelf(for tagID: Tag.DatabaseID?) -> WorkTopicScrollMemory {
        if let existing = shelves[tagID] { return existing }
        let result = WorkTopicScrollMemory()
        shelves[tagID] = result
        return result
    }
}

@MainActor @Observable final class WorkTopicBrowsingState: TopicBrowsingState {
    var selection: WorkTopicSelection?
    var returnCharacterID: Tag.DatabaseID?

    func resolvedSelection(in detail: WorkDetail) -> WorkTopicSelection? {
        if let returnCharacterID, detail.section(for: returnCharacterID) != nil { return .character(returnCharacterID) }
        return WorkTopicSelection.resolved(selection, in: detail)
    }
    var prefersTitle = false
    let selector = WorkTopicScrollMemory()
}

@MainActor @Observable final class CharacterTopicBrowsingState: TopicBrowsingState {
    var unmatchedExpanded: Bool?
    let hostID = UUID()
    private var sectionOrder: [String] = []
    // Every work owns its peer list position when its row leaves the viewport.
    @ObservationIgnored var peerRailOffsets: [Tag.DatabaseID: CGFloat] = [:]
    private var peerOrders: [Tag.DatabaseID: [Tag.DatabaseID]] = [:]
    var localHero: CharacterPanelScrollAnchor?
    private(set) var sharedNameplateSizing: [String: CharacterNameplateSizing] = [:]

    func nameplateSizing(for section: CharacterWorkBookSection, singlePanel: Bool) -> CharacterNameplateSizing {
        sharedNameplateSizing[section.id] ?? CharacterNameplateSizing(count: section.bookCount, singlePanel: singlePanel)
    }

    func orderedSections(in detail: CharacterDetail) -> [CharacterWorkBookSection] {
        Self.ordered(detail.sections, retaining: sectionOrder)
    }

    static func ordered(_ incoming: [CharacterWorkBookSection], retaining order: [String]) -> [CharacterWorkBookSection] {
        guard !order.isEmpty else { return incoming }
        var remaining = Dictionary(uniqueKeysWithValues: incoming.map { ($0.id, $0) })
        let shared = order.compactMap { remaining.removeValue(forKey: $0) }.filter { $0.work != nil }
        return shared + incoming.filter { remaining[$0.id] != nil && $0.work != nil } + incoming.filter { $0.work == nil }
    }

    func peers(in members: [TagDisplaySummary], workID: Tag.DatabaseID, current: Tag.DatabaseID) -> [TagDisplaySummary] {
        let others = members.filter { $0.id != current }
        guard let order = peerOrders[workID] else { return others }
        var remaining = Dictionary(uniqueKeysWithValues: others.map { ($0.id, $0) })
        return order.compactMap { remaining.removeValue(forKey: $0) } + others.filter { remaining[$0.id] != nil }
    }

    func exchangePeer(_ selected: Tag.DatabaseID, with previous: Tag.DatabaseID, workID: Tag.DatabaseID,
                      members: [TagDisplaySummary]) {
        let others = peers(in: members, workID: workID, current: previous)
        peerOrders[workID] = others.map { $0.id == selected ? previous : $0.id }
    }

    func prepareHandoff(from old: CharacterDetail, to new: CharacterDetail, workID: Tag.DatabaseID,
                        viewport: TopicPageGeometry, fields: BookCardFields) {
        let oldSections = orderedSections(in: old)
        let newSections = Self.ordered(new.sections, retaining: oldSections.map(\.id))
        let geometry = CharacterPanelScrollGeometry(viewportHeight: viewport.height)
        let offset = verticalOffset ?? geometry.travel
        // Shared nameplates keep the sizing policy of their first character during this visit.
        // Re-evaluating that policy with the live viewport preserves natural window resizing.
        let sharedIDs = Set(newSections.map(\.id))
        let nextSizing = Dictionary(uniqueKeysWithValues: oldSections.filter { sharedIDs.contains($0.id) }.map {
            ($0.id, nameplateSizing(for: $0, singlePanel: oldSections.count == 1))
        })
        let previous = CharacterPanelGeometry(sections: oldSections, viewport: viewport, fields: fields,
                                              unmatchedExpanded: unmatchedExpanded, sizing: sharedNameplateSizing)
        let next = CharacterPanelGeometry(sections: newSections, viewport: viewport, fields: fields,
                                          unmatchedExpanded: unmatchedExpanded, sizing: nextSizing)
        let from = oldSections.firstIndex { $0.work?.id == workID }
        let to = newSections.firstIndex { $0.work?.id == workID }
        let shift = to.map { next.origins[$0] } ?? 0
        let delta = shift - (from.map { previous.origins[$0] } ?? 0)
        let limit = geometry.maximumOffset(contentHeight: next.height, viewportHeight: viewport.height)
        let oldCompactOffset = localHero?.compactOffset ?? geometry.travel
        let progress = geometry.expansion(offset: offset, anchor: localHero)
        var target = min(limit, max(geometry.travel, offset + delta))
        if progress > 0 {
            let oldID = localHero?.sectionID ?? oldSections.first?.id
            let activeID = oldID.flatMap { id in newSections.contains { $0.id == id } ? id : nil }
                ?? to.map { newSections[$0].id } ?? CharacterPanelScrollGeometry.emptyID
            let compactOffset = min(limit, max(geometry.travel, oldCompactOffset + delta))
            let anchor = CharacterPanelScrollAnchor(sectionID: activeID, compactOffset: compactOffset, reveal: localHero?.reveal ?? 0)
            // Preserve an in-flight, partially open glass surface when the incoming shelves change height.
            target = max(0, compactOffset - (oldCompactOffset - offset))
            localHero = activeID == newSections.first?.id && compactOffset == geometry.travel && anchor.reveal == 0 ? nil : anchor
        } else {
            localHero = nil
        }
        sharedNameplateSizing = nextSizing
        sectionOrder = newSections.map(\.id)
        resetShelves()
        verticalOffset = target
        scrollAdjustment = ScrollAdjustment(offset: target)
    }

    func showsUnmatched(hasWorks: Bool) -> Bool { unmatchedExpanded ?? !hasWorks }
}

@MainActor final class WorkDetailRouteScrollOffsetStore {
    private var topicVisits: [LibraryRoute.ID: UnifiedTopicVisit] = [:]
    // The source stack identifies a visit. Changing editions replaces only the
    // leaf, and opening a nested detail (even of the same book) owns a new visit.
    private var bookVisits: [ArraySlice<LibraryRoute>: BookDetailVisit] = [:]

    func bookVisit(in path: [LibraryRoute], at index: Int) -> BookDetailVisit {
        let source = path.prefix(index)
        if let visit = bookVisits[source] { return visit }
        let visit = BookDetailVisit()
        bookVisits[source] = visit
        return visit
    }

    // Opening the source topic again from its book must preserve both visits.
    private func topicKey(_ path: [LibraryRoute], at index: Int) -> String {
        let route = path[index]
        return path.prefix(index).contains(route) ? "\(route.id)@\(index)" : route.id
    }

    func topicVisit(in path: [LibraryRoute], at index: Int) -> UnifiedTopicVisit? {
        guard path.indices.contains(index) else { return nil }
        return topicVisit(for: path[index], key: topicKey(path, at: index))
    }

    func topicVisit(for route: LibraryRoute, key: String? = nil) -> UnifiedTopicVisit? {
        let visitKey = key ?? route.id
        if let visit = topicVisits[visitKey] { return visit }
        let entry: UnifiedTopicEntry
        switch route {
        case .workDetail(let id): entry = .work(id)
        case .creatorDetail(let kind, let id): entry = .creator(kind, id)
        case .characterDetail(let id): entry = .character(id)
        case .bookDetail, .collectionDetail, .relationships, .management: return nil
        }
        let visit = UnifiedTopicVisit(entry: entry)
        topicVisits[visitKey] = visit
        return visit
    }

    private var workStates: [LibraryRoute.ID: WorkTopicBrowsingState] = [:]

    func workState(for routeID: LibraryRoute.ID) -> WorkTopicBrowsingState {
        if let existing = workStates[routeID] { return existing }
        let state = WorkTopicBrowsingState()
        workStates[routeID] = state
        return state
    }

    private var characterStates: [LibraryRoute.ID: CharacterTopicBrowsingState] = [:]

    func characterState(for routeID: LibraryRoute.ID) -> CharacterTopicBrowsingState {
        if let existing = characterStates[routeID] { return existing }
        let state = CharacterTopicBrowsingState()
        characterStates[routeID] = state
        return state
    }

    struct Layer: Identifiable {
        let id: String
        let index: Int
        let route: LibraryRoute
    }

    func layers(for path: [LibraryRoute]) -> [Layer] {
        path.enumerated().map { index, route in
            let id: String
            if case .bookDetail = route { id = bookVisit(in: path, at: index).hostID.uuidString }
            else if case .collectionDetail = route { id = "\(route.id)@\(index)" }
            else if path.prefix(index).contains(route) { id = topicKey(path, at: index) }
            else if case .characterDetail = route { id = characterState(for: route.id).hostID.uuidString }
            else { id = route.id }
            return Layer(id: id, index: index, route: route)
        }
    }

    func switchingCharacter(in path: [LibraryRoute], from sourceCharacterID: Tag.DatabaseID, to characterID: Tag.DatabaseID,
                            sourceWorkContainsCharacter: Bool?) -> [LibraryRoute] {
        let old = LibraryRoute.characterDetail(sourceCharacterID)
        let route = LibraryRoute.characterDetail(characterID)
        guard path.last == old, route != old else { return path }
        characterStates[route.id] = characterState(for: old.id)
        if let source = path.dropLast().last, case .workDetail = source {
            let sourceState = workState(for: source.id)
            // If a catalog invalidation evicted the source snapshot, validate on its next mount.
            sourceState.returnCharacterID = sourceWorkContainsCharacter == nil ? characterID : nil
            if sourceWorkContainsCharacter == true { sourceState.selection = .character(characterID) }
        }
        return Array(path.dropLast()) + [route]
    }

    func clearAfterBaseDestinationChange() {
        bookVisits.removeAll()
        topicVisits.removeAll()
        workStates.removeAll()
        characterStates.removeAll()
    }

    func pruneAfterPathChange(oldPath: [LibraryRoute], newPath: [LibraryRoute]) {
        bookVisits = bookVisits.filter { source, _ in
            guard newPath.starts(with: source),
                  case .bookDetail = newPath.dropFirst(source.count).first else { return false }
            return true
        }
        let retained = Set(newPath.map(\.id))
        let visitKeys = Set(newPath.indices.map { topicKey(newPath, at: $0) })
        topicVisits = topicVisits.filter { visitKeys.contains($0.key) }
        workStates = workStates.filter { retained.contains($0.key) }
        characterStates = characterStates.filter { retained.contains($0.key) }
    }
}

enum WorkDetailSectionContentWeight: Equatable {
    case full
    case placeholder
}

enum WorkDetailSectionViewportPolicy {
    static let initialVisibleIndex = 0
    static let prefetchDistance = 1
    static let maximumTrackedDistance = 4

    static func contentWeight(
        for index: Int,
        visibleRange: ClosedRange<Int>?,
        totalCount: Int
    ) -> WorkDetailSectionContentWeight {
        guard totalCount > 0 else {
            return .placeholder
        }

        let lowerBound: Int
        let upperBound: Int
        if let visibleRange {
            lowerBound = max(visibleRange.lowerBound - prefetchDistance, 0)
            upperBound = min(visibleRange.upperBound + prefetchDistance, totalCount - 1)
        } else {
            lowerBound = 0
            upperBound = min(WorkDetailSectionRenderBudget.initialUnlockedCount - 1, totalCount - 1)
        }

        return (lowerBound...upperBound).contains(index) ? .full : .placeholder
    }

    static func visibleRange(afterVisibilityChange visibleIndices: Set<Int>, totalCount: Int) -> ClosedRange<Int>? {
        guard totalCount > 0, let minIndex = visibleIndices.min(), let maxIndex = visibleIndices.max() else {
            return nil
        }
        return max(minIndex, 0)...min(maxIndex, totalCount - 1)
    }
}

enum LibraryRouteMountContent: Equatable {
    case transitionShell
    case full
}

enum LibraryRouteMountDeferralPolicy {
    static let activationAnimationPolicy: LibraryRouteBackingActivationAnimationPolicy = .disabledAnimation
    static let contentReplacementAnimationPolicy: LibraryRouteBackingActivationAnimationPolicy = .disabledAnimation
    static let contentReplacementTransitionStyle: LibraryRouteTransitionStyle = .identity

    static func deferredRouteIDs(from oldPath: [LibraryRoute], to newPath: [LibraryRoute]) -> Set<LibraryRoute.ID> {
        if newPath.count == oldPath.count {
            guard let oldTop = oldPath.last,
                  let newTop = newPath.last,
                  oldTop != newTop,
                  newPath.dropLast().last == oldTop else {
                return []
            }
        }
        return deferredTopShellRouteID(in: newPath)
    }

    static func content(for route: LibraryRoute, deferredRouteIDs: Set<LibraryRoute.ID>) -> LibraryRouteMountContent {
        switch route {
        case .workDetail, .characterDetail, .creatorDetail, .bookDetail:
            return deferredRouteIDs.contains(route.id) ? .transitionShell : .full
        case .management, .relationships, .collectionDetail:
            return .full
        }
    }

    private static func deferredTopShellRouteID(in path: [LibraryRoute]) -> Set<LibraryRoute.ID> {
        guard let topRoute = path.last else {
            return []
        }
        switch topRoute {
        case .workDetail, .characterDetail, .creatorDetail, .bookDetail:
            return [topRoute.id]
        case .management, .relationships, .collectionDetail:
            return []
        }
    }
}

enum LibraryRoutePresentation {
    static func layerState(
        routeID: LibraryRoute.ID,
        index: Int,
        pathCount: Int,
        transitionBackingRouteIDs: Set<LibraryRoute.ID>
    ) -> LibraryRouteLayerState {
        guard !isTopRoute(index: index, pathCount: pathCount) else {
            return .active
        }
        return transitionBackingRouteIDs.contains(routeID) ? .transitionBacking : .frozen
    }

    static func isTopRoute(index: Int, pathCount: Int) -> Bool {
        index == pathCount - 1
    }

    static func allowsHitTesting(layerState: LibraryRouteLayerState) -> Bool {
        layerState == .active
    }

    static func contentWeight(for layerState: LibraryRouteLayerState) -> LibraryRouteContentWeight {
        switch layerState {
        case .active, .transitionBacking:
            return .full
        case .frozen:
            return .frozenPlaceholder
        }
    }

    static func transitionStyle(for route: LibraryRoute) -> LibraryRouteTransitionStyle {
        switch route {
        case .management, .relationships, .bookDetail, .collectionDetail, .workDetail, .characterDetail, .creatorDetail:
            return .trailingMoveOpacity
        }
    }

    static func frozenContentPolicy(for route: LibraryRoute) -> LibraryRouteFrozenContentPolicy {
        switch route {
        case .management, .relationships, .bookDetail, .collectionDetail, .workDetail, .characterDetail, .creatorDetail:
            return .placeholderOnly
        }
    }
}

enum LibraryRouteTransitionBackingResolver {
    static let activationAnimationPolicy: LibraryRouteBackingActivationAnimationPolicy = .disabledAnimation

    static func backingRouteIDs(from oldPath: [LibraryRoute], to newPath: [LibraryRoute]) -> Set<LibraryRoute.ID> {
        if newPath.count > oldPath.count {
            return oldPath.last.map { [$0.id] } ?? []
        }
        if newPath.count < oldPath.count {
            return newPath.last.map { [$0.id] } ?? []
        }
        if let oldTop = oldPath.last, newPath.dropLast().last == oldTop {
            return [oldTop.id]
        }
        return []
    }
}
