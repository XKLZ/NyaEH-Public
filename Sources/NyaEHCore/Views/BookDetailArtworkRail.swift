import SwiftUI

struct DetailArtworkPaging: Equatable {
    let ids: [Tag.DatabaseID]
    let capacity: Int
    let viewport: CGFloat
    let column: CGFloat
    var last: Int { max(0, ids.count - capacity) }
    static let gutter: CGFloat = 32

    init(ids: [Tag.DatabaseID], width: CGFloat) {
        self.ids = ids
        let minimum: CGFloat = 128
        let fits = CGFloat(ids.count) * minimum <= width || ids.count <= 1
        viewport = max(1, width - (fits ? 0 : 2 * Self.gutter))
        capacity = fits ? max(1, ids.count) : max(1, Int(viewport / minimum))
        column = viewport / CGFloat(capacity)
    }

    func first(at offset: CGFloat) -> Int {
        min(last, max(0, Int((offset / column).rounded())))
    }

    func target(from first: Int, forward: Bool) -> Int {
        if forward { return min(last, first + capacity) }
        // Retrace the previous full group from a partially overlapping last group.
        if first == last && first > 0 { return ((first - 1) / capacity) * capacity }
        return max(0, first - capacity)
    }
}

struct DetailArtworkRail<Cell: View>: View {
    let ids: [Tag.DatabaseID]
    let width: CGFloat
    let height: CGFloat
    let memory: BookDetailRailMemory
    let scope: Tag.DatabaseID?
    let localizer: AppLocalizer
    @Binding var spotlight: DetailArtworkSpotlight
    @ViewBuilder let cell: (Int) -> Cell

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position = ScrollPosition()
    @State private var offset: CGFloat?
    @State private var scrolling = false

    private var key: String { "detail.artwork.rail." + (scope.map(String.init) ?? "unassigned") }

    var body: some View {
        let grid = DetailArtworkPaging(ids: ids, width: width)
        let restore = memory.first(in: ids, capacity: grid.capacity)
        let first = offset.map(grid.first) ?? restore
        HStack(spacing: 0) {
            if grid.last > 0 { arrow(false, grid, first) }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(ids.enumerated(), id: \.element) { index, _ in
                        cell(index).frame(width: grid.column, height: height)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .defaultScrollAnchor(UnitPoint(x: CGFloat(restore) / CGFloat(max(1, grid.last)), y: 0), for: .initialOffset)
            .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
            .scrollPosition($position)
            .frame(width: grid.viewport, height: height)
            .onScrollPhaseChange { _, phase in
                scrolling = phase.isScrolling
                if scrolling { spotlight.setScrolling(true) }
            }
            .onScrollGeometryChange(for: CGFloat?.self) { geometry in
                guard abs(geometry.containerSize.width - grid.viewport) < 1 else { return nil }
                return geometry.contentOffset.x
            } action: { old, x in
                guard let x else { return }
                if old != nil, x != offset { spotlight.setScrolling(true) }
                offset = x
            }
            .onChange(of: grid, initial: true) {
                jump(to: memory.first(in: ids, capacity: grid.capacity), grid, animated: false)
            }
            .task(id: RestingPosition(grid: grid, x: offset, moving: scrolling)) {
                // Phase-less wheels can stop mid-column. Settle those too, without
                // scheduling a conflicting animation while inertia is active.
                guard !scrolling, let offset else { return }
                if spotlight.scrolling || abs(offset - CGFloat(first) * grid.column) > 0.5 {
                    try? await Task.sleep(for: .milliseconds(125))
                    guard !Task.isCancelled, !scrolling else { return }
                    if abs(offset - CGFloat(first) * grid.column) > 0.5 {
                        jump(to: first, grid, animated: true)
                    }
                    if grid.last > 0 { memory.remember(first, in: ids) }
                }
                spotlight.setScrolling(false)
            }
            .accessibilityIdentifier(key)
            if grid.last > 0 { arrow(true, grid, first) }
        }
    }

    private struct RestingPosition: Equatable {
        let grid: DetailArtworkPaging
        let x: CGFloat?
        let moving: Bool
    }

    private func arrow(_ forward: Bool, _ grid: DetailArtworkPaging, _ first: Int) -> some View {
        let title = localizer.string(forward ? .nextPage : .previousPage)
        let target = grid.target(from: first, forward: forward)
        return Button {
            spotlight.setScrolling(true)
            memory.remember(target, in: ids)
            jump(to: target, grid, animated: true)
        } label: {
            Image(systemName: forward ? "chevron.right" : "chevron.left")
                .font(.callout.bold()).frame(width: 26, height: 26)
                .background(.primary.opacity(0.08), in: Circle())
                .frame(width: DetailArtworkPaging.gutter, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(target == first)
        .accessibilityLabel(title)
        .accessibilityIdentifier(key + (forward ? ".next" : ".previous"))
        .help(title)
    }

    private func jump(to index: Int, _ grid: DetailArtworkPaging, animated: Bool) {
        withAnimation(animated && !reduceMotion ? .smooth(duration: 0.24) : nil) {
            position.scrollTo(x: CGFloat(index) * grid.column)
        }
    }
}
