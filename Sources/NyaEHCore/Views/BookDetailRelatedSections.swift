import SwiftUI

struct BookDetailSeriesNavigation {
    let collection: BookCollection
    let members: BookDetailSeries
    let index: Int
    let catalog: CatalogStore
    let scope: BookDetailVisit.SeriesScope
    let memory: SeriesDirectoryPosition
    let titleMode: BookTitleDisplayMode
    let localizer: AppLocalizer
    let onOpen: () -> Void
    let onSelect: (LibraryBook) -> Void
    let onManage: (() -> Void)?

    // Directory controls occupy the same bands as the two closed selectors.
    // Fade the outgoing label first so words never overlap during a cover flight.
    @MainActor static let controlTransition = AnyTransition.asymmetric(
        insertion: .opacity.animation(.easeIn(duration: 0.08).delay(0.09)),
        removal: .opacity.animation(.easeOut(duration: 0.08))
    )
}

/// Keep a logical row across window-size changes, never a pixel offset from a different layout.
@MainActor
final class SeriesDirectoryPosition {
    var firstRow: Int?
    // Fractional position is only used for a click during momentum.
    var liveRow: CGFloat?

    func start(current: Int, count: Int) -> Int {
        let last = max(0, count - SeriesDirectoryGrid.capacity)
        if let firstRow, firstRow <= last, (firstRow..<(firstRow + SeriesDirectoryGrid.capacity)).contains(current) {
            return firstRow
        }
        return min(last, max(0, current - 1))
    }
}

struct SeriesDirectoryGrid: Equatable {
    static let capacity = 4
    let height: CGFloat
    let count: Int
    var bar: CGFloat { min(52, floor(height * 0.13)) }
    var stride: CGFloat { floor((height - 2 * bar) / CGFloat(Self.capacity)) }
    var rows: Int { min(count, Self.capacity) }
    var viewport: CGFloat { stride * CGFloat(rows) }
    var last: Int { count - rows }
    var thumbnailHeight: CGFloat { min(80, stride - 12) }
    var thumbnailWidth: CGFloat { thumbnailHeight * BookDetailHeroMotionMetrics.coverAspectRatio }

    enum Origin: Equatable {
        case row(CGFloat)
        case above, below
    }

    func origin(for index: Int, top: CGFloat) -> Origin {
        let row = CGFloat(index) - top
        if row <= -1 { return .above }
        if row >= CGFloat(rows) { return .below }
        return .row(row)
    }

    func top(at y: CGFloat) -> Int {
        min(last, max(0, Int((y / stride).rounded())))
    }

    /// A short, phase-less wheel stroke can be less than half a row.
    /// Don't snap it straight back to the row where it started.
    func restingRow(at y: CGFloat, from settled: Int?) -> Int {
        let nearest = top(at: y)
        guard let settled, nearest == settled else { return nearest }
        let delta = y - CGFloat(settled) * stride
        guard abs(delta) > 0.5 else { return nearest }
        return min(last, max(0, settled + (delta > 0 ? 1 : -1)))
    }
}

struct BookDetailSeriesEntry: View {
    let series: BookDetailSeriesNavigation
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    var body: some View {
        Button(action: open) {
            HStack(spacing: 6) {
                Group {
                    if hovered && !reduceMotion {
                        Image(systemName: "arrow.left")
                            .phaseAnimator([false, true]) { icon, moving in
                                icon.offset(x: moving ? -4 : 0)
                            } animation: { _ in .easeInOut(duration: 0.65) }
                    } else {
                        Image(systemName: hovered ? "arrow.left" : "books.vertical")
                    }
                }
                .frame(width: 18)
                Text(series.collection.name).lineLimit(1)
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(hovered ? Color.accentColor : .primary)
            .padding(.horizontal, 10).frame(height: 30)
            .background(Color.accentColor.opacity(hovered ? 0.1 : 0), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { active in
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { hovered = active }
        }
        .help(series.collection.name)
        .accessibilityIdentifier("detail.series.picker")
    }
}

struct BookDetailSeriesDirectory: View {
    let series: BookDetailSeriesNavigation
    let grid: SeriesDirectoryGrid
    // Frozen for one opening. The initial zero offset reported by AppKit
    // must not change the landing row while the cover is moving into it.
    let initial: Int
    let movingID: LibraryBook.ID?
    let dismiss: () -> Void
    let select: (LibraryBook) -> Void
    let active: Bool
    let trackingMenu: Bool
    @State private var position = ScrollPosition()
    @State private var offset: CGFloat?
    @State private var settled: Int?
    @State private var scrolling = false
    @State private var cursor: Int?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var first: Int { offset.map(grid.top) ?? initial }
    private var localizer: AppLocalizer { series.localizer }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if active { header.transition(BookDetailSeriesNavigation.controlTransition) }
            }
            .frame(height: grid.bar)
            list
            Spacer(minLength: 0)
            ZStack {
                if active {
                    HStack(spacing: 2) {
                        browse(-1)
                        Text("\(first + 1)–\(first + grid.rows) / \(grid.count)")
                            .font(.caption).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                            .frame(maxWidth: .infinity)
                        browse(1)
                    }
                    .foregroundStyle(.secondary)
                    .transition(BookDetailSeriesNavigation.controlTransition)
                }
            }
            .frame(height: grid.bar)
        }
        .frame(height: grid.height)
        .background {
            if active {
                SeriesDirectoryTracking(trackingMenu: trackingMenu, escape: {
                    guard !trackingMenu else { return false }
                    dismiss()
                    return true
                }, wheel: { lines in
                    guard !trackingMenu else { return false }
                    let start = settled ?? first
                    let y = CGFloat(start) * grid.stride - lines * 10
                    let target = grid.restingRow(at: y, from: start)
                    settled = target
                    jump(to: target, animated: true)
                    return true
                })
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear {
            settled = initial
            jump(to: initial, animated: false)
            focused = true
        }
        .onExitCommand(perform: dismiss)
        .onKeyPress(.upArrow) { moveCursor(-1) }
        .onKeyPress(.downArrow) { moveCursor(1) }
        .onKeyPress(.return) {
            let index = cursor ?? series.index
            guard series.members.books.indices.contains(index) else { return .ignored }
            select(series.members.books[index])
            return .handled
        }
    }

    private func moveCursor(_ step: Int) -> KeyPress.Result {
        let range = first..<(first + grid.rows)
        let from = cursor ?? series.index
        let index = range.contains(from) ? min(grid.count - 1, max(0, from + step))
            : (step > 0 ? first : range.upperBound - 1)
        cursor = index
        if !range.contains(index) {
            jump(to: min(index, max(first, index - grid.rows + 1)), animated: true)
        }
        return .handled
    }

    private var header: some View {
        HStack(spacing: 4) {
            Button(action: dismiss) {
                Image(systemName: "arrow.left").frame(width: 24, height: 28)
            }
            .help(localizer.string(.back))
            .accessibilityLabel(localizer.string(.back))
            .accessibilityIdentifier("detail.series.close")
            Button(action: open) {
                Text(series.collection.name).lineLimit(1).font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .help(series.collection.name)
            .accessibilityIdentifier("detail.series.open")
            Menu {
                if let manage = series.onManage {
                    Button(localizer.string(.cardManageSeries), systemImage: "slider.horizontal.3") {
                        dismiss()
                        manage()
                    }
                    .accessibilityIdentifier("detail.series.manage")
                }
                Divider()
                Button(localizer.string(.detailPreviousBook), systemImage: "chevron.left") {
                    if let target = series.members.previous { select(target) }
                }.disabled(series.members.previous == nil)
                Button(localizer.string(.detailNextBook), systemImage: "chevron.right") {
                    if let target = series.members.next { select(target) }
                }.disabled(series.members.next == nil)
            } label: {
                Label(localizer.string(.managementMoreActions), systemImage: "ellipsis")
                    .labelStyle(.iconOnly).frame(width: 24, height: 28)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityIdentifier("detail.series.more")
        }
        .buttonStyle(.plain)
    }

    private var list: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(series.members.books.enumerated(), id: \.element.groupedCoverKey) { index, book in
                    SeriesMemberRow(book: book, series: series,
                                    current: book.id == series.members.books[series.index].id,
                                    grid: grid, keyboardFocused: focused && cursor == index,
                                    moving: movingID == book.id, select: select)
                        .frame(height: grid.stride - 4)
                        .padding(.vertical, 2)
                }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .defaultScrollAnchor(UnitPoint(x: 0, y: CGFloat(min(initial, grid.last)) / CGFloat(max(1, grid.last))), for: .initialOffset)
        .scrollTargetBehavior(.viewAligned(limitBehavior: .never))
        .scrollPosition($position)
        .frame(height: grid.viewport)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in
            offset = y
            let top = grid.top(at: y)
            if abs(y - CGFloat(top) * grid.stride) <= 0.5 { settled = top }
            series.memory.firstRow = top
            series.memory.liveRow = y / grid.stride
        }
        .onScrollPhaseChange { _, phase in
            scrolling = phase != .idle
            if phase == .interacting { cursor = nil }
        }
        .task(id: scrolling ? nil : offset) {
            // Phase-less mouse wheels can stop between rows on macOS.
            guard !scrolling, let offset, abs(offset - CGFloat(first) * grid.stride) > 0.5 else { return }
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, !scrolling else { return }
            jump(to: grid.restingRow(at: offset, from: settled), animated: true)
        }
        .onChange(of: grid) { old, new in
            jump(to: min(new.last, old.top(at: offset ?? 0)), animated: false)
        }
        .mask {
            LinearGradient(stops: [
                .init(color: .black.opacity(scrolling && first > 0 ? 0 : 1), location: 0),
                .init(color: .black, location: 0.06), .init(color: .black, location: 0.94),
                .init(color: .black.opacity(scrolling && first < grid.last ? 0 : 1), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        .accessibilityIdentifier("detail.series.directory")
    }

    private func browse(_ step: Int) -> some View {
        let title = localizer.string(step < 0 ? .detailSeriesBrowseUp : .detailSeriesBrowseDown)
        return Button { jump(to: first + step, animated: true) } label: {
            Image(systemName: step < 0 ? "chevron.up" : "chevron.down").frame(width: 24, height: 26)
        }
        .buttonStyle(.plain)
        .help(title).accessibilityLabel(title)
        .accessibilityIdentifier(step < 0 ? "detail.series.up" : "detail.series.down")
        .disabled(!(0...grid.last).contains(first + step))
    }

    private func jump(to index: Int, animated: Bool) {
        withAnimation(animated && !reduceMotion ? .easeOut(duration: 0.19) : nil) {
            position.scrollTo(y: CGFloat(index) * grid.stride)
        }
    }

    private func open() {
        dismiss()
        series.onOpen()
    }
}

/// A SwiftUI hover region may end at the nested NSScrollView's edge. Track the
/// whole column in window coordinates, including gaps between the rows and bars.
private struct SeriesDirectoryTracking: NSViewRepresentable {
    let trackingMenu: Bool
    let escape: () -> Bool
    let wheel: (CGFloat) -> Bool

    func makeNSView(context: Context) -> Tracker { Tracker() }
    func updateNSView(_ view: Tracker, context: Context) {
        view.escape = escape
        view.wheel = wheel
        view.trackingMenu = trackingMenu
    }
    static func dismantleNSView(_ view: Tracker, coordinator: ()) { view.stop() }

    final class Tracker: NSView {
        var trackingMenu = false {
            didSet { if oldValue != trackingMenu { scheduleExit() } }
        }
        private var outside = false {
            didSet { if oldValue != outside { scheduleExit() } }
        }
        private var exitTask: Task<Void, Never>?
        var escape: (() -> Bool)?
        var wheel: ((CGFloat) -> Bool)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow],
                                           owner: self, userInfo: nil))
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .keyDown, .scrollWheel]) { [weak self] event in
                guard let self, let window, event.window === window, window.attachedSheet == nil,
                      !isHiddenOrHasHiddenAncestor else { return event }
                if event.type == .mouseMoved {
                    outside = !bounds.contains(convert(event.locationInWindow, from: nil))
                } else if event.type == .scrollWheel {
                    if !event.hasPreciseScrollingDeltas, event.phase.isEmpty, event.momentumPhase.isEmpty,
                       event.scrollingDeltaY != 0, visibleRect.contains(convert(event.locationInWindow, from: nil)),
                       wheel?(event.scrollingDeltaY) == true { return nil }
                } else if event.keyCode == 53, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                          !(window.firstResponder is NSTextView), escape?() == true {
                    // Escape otherwise reaches the application's navigation shortcut first.
                    return nil
                }
                return event
            }
        }

        override func mouseEntered(with event: NSEvent) { outside = false }
        override func mouseExited(with event: NSEvent) { outside = true }

        private func scheduleExit() {
            exitTask?.cancel()
            exitTask = nil
            guard outside, !trackingMenu else { return }
            // Let an opening menu begin tracking before the pointer reaches its window.
            exitTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(110))
                guard !Task.isCancelled, let self, outside, !trackingMenu, window != nil else { return }
                _ = escape?()
            }
        }

        func stop() {
            exitTask?.cancel()
            exitTask = nil
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
        }
    }
}

private struct SeriesMemberRow: View {
    let book: LibraryBook
    let series: BookDetailSeriesNavigation
    let current: Bool
    let grid: SeriesDirectoryGrid
    let keyboardFocused: Bool
    let moving: Bool
    let select: (LibraryBook) -> Void
    @State private var hovered = false
    @Environment(\.nyaehAccentColor) private var accent
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let title = BookTitleFormatter.displayTitle(for: book, mode: series.titleMode)
        let reading = BookDetailReadingStatus(book: book, state: series.catalog.readingState(for: book))
        let shape = RoundedRectangle(cornerRadius: 11)
        Button { select(book) } label: {
            HStack(spacing: 7) {
                BookCoverThumbnail(book: book, width: grid.thumbnailWidth, height: grid.thumbnailHeight, cornerRadius: 5,
                                   fitsEntireImage: true, showsFitBackground: false, reservesCanvas: false)
                    .frame(width: grid.thumbnailWidth, height: grid.thumbnailHeight)
                    .opacity(moving ? 0 : 1)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font((grid.stride < 68 ? Font.caption : Font.callout).weight(current ? .semibold : .medium))
                        .lineLimit(grid.stride < 68 ? 1 : 2)
                        .multilineTextAlignment(.leading)
                    DetailReadingIndicator(reading: reading, localizer: series.localizer)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background {
                if current { shape.fill(accent.opacity(0.13)) }
                else if hovered { shape.fill(.primary.opacity(0.07)) }
            }
            .overlay {
                if current || keyboardFocused { shape.strokeBorder(accent, lineWidth: contrast == .increased || keyboardFocused ? 2.5 : 1.5) }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(title)
        .accessibilityAddTraits(current ? .isSelected : [])
        .accessibilityIdentifier("detail.related.series.\(book.id)")
    }
}

private struct DetailReadingIndicator: View {
    let reading: BookDetailReadingStatus
    let localizer: AppLocalizer
    @Environment(\.nyaehAccentColor) private var accent

    var body: some View {
        HStack(spacing: 5) {
            if reading.state?.isCompleted == true {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            } else if let progress = reading.progress {
                ProgressView(value: progress).tint(accent).controlSize(.small)
            }
            Text(reading.description(localizer, compact: true)).monospacedDigit()
                .lineLimit(1).layoutPriority(1)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
