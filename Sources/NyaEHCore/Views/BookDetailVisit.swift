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
    private var characterRails: [Tag.DatabaseID?: BookDetailRailMemory] = [:]
    private var currentEdition: LibraryBook.ID?

    func display(_ book: LibraryBook) {
        if book.id != currentEdition {
            if currentEdition != nil {
                files.expanded = false
                preview.clear()
            }
            currentEdition = book.id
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

@MainActor
final class BookDetailRailMemory {
    var offset: CGFloat = 0
    private var group: Int64?
    private(set) var selection: Int?

    func prepare(group: Int64?) {
        if self.group != group {
            self.group = group
            offset = 0
            selection = nil
        }
    }

    /// Keep manual scrolling on remount and edition changes. A different
    /// logical slot moves the viewport only enough to reveal the whole row.
    func target(index: Int?, itemLength: CGFloat, spacing: CGFloat, inset: CGFloat,
                viewport: CGFloat, limit: CGFloat) -> CGFloat {
        if let index, index != selection {
            selection = index
            let origin = CGFloat(index) * (itemLength + spacing)
            offset = min(origin, max(offset, origin + itemLength + inset * 2 - viewport))
        }
        offset = max(0, min(offset, limit))
        return offset
    }
}

extension View {
    /// Apply directly to a ScrollView with uniformly sized items.
    func bookDetailRail(_ memory: BookDetailRailMemory, position: Binding<ScrollPosition>,
                        axis: Axis = .horizontal, group: Int64? = nil, selectedIndex: Int? = nil, itemLength: CGFloat = 0,
                        spacing: CGFloat = 0, inset: CGFloat = 0) -> some View {
        modifier(BookDetailRailRestoration(memory: memory, position: position, axis: axis, group: group,
                                            selectedIndex: selectedIndex, itemLength: itemLength,
                                            spacing: spacing, inset: inset))
    }
}

private struct DetailScrollMetrics: Equatable {
    let offset, viewport, extent: CGFloat
    var limit: CGFloat { max(0, extent - viewport) }
}

private struct BookDetailRailRestoration: ViewModifier {
    let memory: BookDetailRailMemory
    @Binding var position: ScrollPosition
    let axis: Axis
    let group: Int64?
    let selectedIndex: Int?
    let itemLength, spacing, inset: CGFloat
    @State private var viewport: CGFloat = 0
    @State private var limit: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: DetailScrollMetrics.self) { [axis] geometry in
                if axis == .vertical {
                    DetailScrollMetrics(offset: geometry.contentOffset.y, viewport: geometry.containerSize.height,
                                        extent: geometry.contentSize.height)
                } else {
                    DetailScrollMetrics(offset: geometry.contentOffset.x, viewport: geometry.containerSize.width,
                                        extent: geometry.contentSize.width)
                }
            } action: { _, metrics in
                guard metrics.viewport > 0, metrics.extent > 0 else { return }
                let firstLayout = viewport == 0
                viewport = metrics.viewport
                limit = metrics.limit
                if firstLayout { restore() }
                else { memory.offset = max(0, min(metrics.offset, limit)) }
            }
            .onChange(of: group) { restore() }
            .onChange(of: selectedIndex) { restore() }
    }

    private func restore() {
        guard viewport > 0 else { return }
        memory.prepare(group: group)
        let target = memory.target(index: selectedIndex, itemLength: itemLength, spacing: spacing,
                                   inset: inset, viewport: viewport, limit: limit)
        if axis == .vertical { position.scrollTo(y: target) }
        else { position.scrollTo(x: target) }
    }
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
