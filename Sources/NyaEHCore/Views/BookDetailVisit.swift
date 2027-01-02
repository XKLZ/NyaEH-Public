import SwiftUI

/// Retained only while this detail remains on the window's navigation stack.
/// Raw offsets don't participate in observation or retain rendered content.
@MainActor
final class BookDetailVisit {
    let hostID = UUID()
    let actions = BookDetailActionRequests()
    let files = BookDetailFileState()
    let preview = BookDetailPreviewMemory()
    var verticalOffset: CGFloat = 0
    private var seriesPositions: [SeriesScope: SeriesDirectoryPosition] = [:]
    let artwork = BookDetailArtworkSelection()
    private var characterRails: [Tag.DatabaseID?: BookDetailRailMemory] = [:]
    private var currentEdition: LibraryBook.ID?

    func display(_ book: LibraryBook) {
        if book.id != currentEdition {
            if currentEdition != nil {
                files.expanded = false
                preview.clear()
            }
            currentEdition = book.id
            artwork.reset()
            characterRails.removeAll()
        }
    }

    struct SeriesScope: Hashable {
        let collectionID: BookCollection.DatabaseID
        let hidden: Bool
    }

    func seriesPosition(for scope: SeriesScope) -> SeriesDirectoryPosition {
        if let memory = seriesPositions[scope] { return memory }
        let memory = SeriesDirectoryPosition()
        seriesPositions[scope] = memory
        return memory
    }

    func characters(for workID: Tag.DatabaseID?) -> BookDetailRailMemory {
        if let memory = characterRails[workID] { return memory }
        let memory = BookDetailRailMemory()
        characterRails[workID] = memory
        return memory
    }
}

@MainActor @Observable
final class BookDetailArtworkSelection {
    var selectedID: Tag.DatabaseID?
    var expanded = false

    func reconcile(_ ids: [Tag.DatabaseID]) {
        if let selectedID, ids.contains(selectedID) { return }
        selectedID = ids.first
    }

    func reset() {
        selectedID = nil
        expanded = false
    }
}

/// Remember a real character across changes in asset availability. If that
/// character leaves the work, fall back to the nearest surviving column.
@MainActor
final class BookDetailRailMemory {
    private(set) var firstID: Tag.DatabaseID?
    private var ordinal = 0

    func remember(_ index: Int, in ids: [Tag.DatabaseID]) {
        guard ids.indices.contains(index) else { return }
        firstID = ids[index]
        ordinal = index
    }

    func first(in ids: [Tag.DatabaseID], capacity: Int) -> Int {
        let index = firstID.flatMap { ids.firstIndex(of: $0) } ?? ordinal
        return min(index, max(0, ids.count - capacity))
    }
}

private struct DetailScrollMetrics: Equatable {
    let offset, viewport, extent: CGFloat
    var limit: CGFloat { max(0, extent - viewport) }
}

/// A frozen detail is replaced by a lightweight shell. On remount the tags and
/// deferred sections can arrive after the initial layout. Keep the requested
/// offset until it fits or the user takes over scrolling.
struct BookDetailVerticalRestoration: ViewModifier {
    let visit: BookDetailVisit
    let isActive: Bool
    @State private var position: ScrollPosition
    @State private var restoring = true

    init(visit: BookDetailVisit, isActive: Bool) {
        self.visit = visit
        self.isActive = isActive
        // Seed once per mounted visit. Edition changes keep the live scroll view.
        _position = State(initialValue: ScrollPosition(y: visit.verticalOffset))
    }

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: DetailScrollMetrics.self) { geometry in
                DetailScrollMetrics(offset: max(0, geometry.contentOffset.y + geometry.contentInsets.top),
                                    viewport: geometry.containerSize.height,
                                    extent: geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom)
            } action: { _, metrics in
                guard isActive, metrics.viewport > 0, metrics.extent > 0 else { return }
                if restoring, visit.verticalOffset > 0, abs(metrics.offset - visit.verticalOffset) > 1 {
                    // A transient height while loading tags is not a new reading position.
                    guard metrics.limit >= visit.verticalOffset else { return }
                    withTransaction(Transaction(animation: nil)) { position.scrollTo(y: visit.verticalOffset) }
                    return
                }
                restoring = false
                visit.verticalOffset = min(metrics.limit, metrics.offset)
            }
            .onScrollPhaseChange { _, phase in
                if phase == .tracking || phase == .interacting { restoring = false }
            }
    }
}
