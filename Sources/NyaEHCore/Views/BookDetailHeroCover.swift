import SwiftUI

struct BookDetailHeroSurface: View {
    let layout: BookDetailHeroMotionMetrics.Layout
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: layout.cornerRadius, style: .continuous)
        Group {
            if reduceTransparency {
                shape.fill(Color(nsColor: .windowBackgroundColor))
            } else {
                Color.clear.glassEffect(.regular, in: shape)
            }
        }
        .overlay { if contrast == .increased { shape.strokeBorder(.primary.opacity(0.4)) } }
        .frame(width: layout.cardFrame.width, height: layout.cardFrame.height)
        .position(x: layout.cardFrame.midX, y: layout.cardFrame.midY)
        .allowsHitTesting(false)
    }
}

/// A terminal event consumes this selection once. A late exit or menu callback
/// from an earlier opening cannot close a new directory or commit another book.
struct HeroSeriesSelection {
    private(set) var owner: LibraryBook.ID?
    private(set) var generation = 0
    private(set) var openingRow = 0
    var isOpen: Bool { owner != nil }

    mutating func open(_ book: LibraryBook.ID, firstRow: Int = 0) {
        generation += 1
        openingRow = firstRow
        owner = book
    }

    mutating func finish(_ ticket: Int, current: LibraryBook.ID) -> Bool {
        guard ticket == generation, owner == current else { return false }
        owner = nil
        return true
    }
}

struct BookDetailHeroCover: View {
    let book: LibraryBook
    let editions: BookDetailEditions?
    let layout: BookDetailHeroMotionMetrics.Layout
    let localizer: AppLocalizer
    var series: BookDetailSeriesNavigation?
    var collapseProgress: CGFloat = 0
    var isActive = true
    @State private var selection = HeroSeriesSelection()
    @State private var preview = BookDetailVersionPreview()
    @State private var flight: SeriesCoverFlight?
    @State private var trackingMenu = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let cover = layout.coverFrame
        let ticket = selection.generation
        let active = isActive && layout.showsSeriesEntry && selection.owner == book.id
        ZStack {
            stack(depth: active ? 0 : layout.secondaryOpacity, hideFront: active || flight != nil)
                .scaleEffect(cover.width / layout.expandedCoverSize.width)
                .opacity(active ? 0 : 1)
                .allowsHitTesting(!active)
                .accessibilityHidden(active)

            if !active {
                controls
            }
            if let series, active || flight != nil {
                BookDetailSeriesDirectory(series: series, grid: grid, initial: selection.openingRow,
                                          movingID: flight?.book.id,
                                          dismiss: { finish(ticket) },
                                          select: { finish(ticket, target: $0) },
                                          active: active, trackingMenu: trackingMenu)
                    .id(ticket)
                    .opacity(active ? 1 : 0)
                    .allowsHitTesting(active)
                    .accessibilityHidden(!active)
                    .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { _ in
                        trackingMenu = true
                    }
                    .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { _ in
                        trackingMenu = false
                    }
            }
            if let flight {
                MovingSeriesCover(flight: flight, layout: layout, grid: grid) {
                    if self.flight?.id == flight.id { self.flight = nil }
                }
                .id(flight.book.id)
                .transition(.identity)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .animation(.easeInOut(duration: reduceMotion ? 0.12 : 0.18), value: active)
        .frame(width: layout.coverColumnWidth, height: grid.height)
        .contentShape(.rect)
        .allowsHitTesting(!layout.isCompact)
        .position(x: cover.midX, y: cover.midY)
        .onChange(of: collapseProgress) { before, after in
            if after > before { finish(ticket) }
        }
        .onChange(of: isActive) { if !isActive { reset() } }
        .onChange(of: series?.scope) { reset() }
        .onChange(of: book.id) {
            if flight?.book.id != book.id { reset() }
        }
        .onDisappear { reset() }
    }

    private var grid: SeriesDirectoryGrid {
        .init(height: min(layout.coverColumnHeight + 2 * BookDetailHeroMotionMetrics.heroInnerPadding,
                          max(layout.cardFrame.height, 200)),
              count: series?.members.books.count ?? 0)
    }

    @ViewBuilder private var controls: some View {
        let y = layout.coverFrame.height / 2 + BookDetailHeroMotionMetrics.controlBand / 2
        if let series, layout.showsSeriesEntry {
            BookDetailSeriesEntry(series: series) {
                trackingMenu = false
                let first = series.memory.start(current: series.index, count: grid.count)
                series.memory.liveRow = CGFloat(first)
                preview.clear()
                selection.open(book.id, firstRow: first)
                move(book, from: series.index, intoDirectory: true)
            }
            .opacity(layout.expandedControlsOpacity)
            .offset(y: -y)
            .transition(BookDetailSeriesNavigation.controlTransition)
        }
        if let editions, layout.showsVersionPicker {
            BookDetailVersionPicker(editions: editions, localizer: localizer, preview: $preview,
                                    availableWidth: layout.expandedTitleWidth, columnWidth: layout.coverColumnWidth)
                .id(book.id)
                .opacity(layout.expandedControlsOpacity)
                .offset(y: y)
                .transition(BookDetailSeriesNavigation.controlTransition)
        }
    }

    private func reset() {
        preview.clear()
        if let owner = selection.owner { _ = selection.finish(selection.generation, current: owner) }
        flight = nil
    }

    private func move(_ target: LibraryBook, from index: Int, intoDirectory: Bool) {
        guard !reduceMotion, let series else { flight = nil; return }
        let row = series.memory.liveRow ?? CGFloat(series.memory.start(current: index, count: grid.count))
        flight = SeriesCoverFlight(book: target, origin: grid.origin(for: index, top: row), intoDirectory: intoDirectory)
    }

    private func finish(_ ticket: Int, target: LibraryBook? = nil) {
        guard selection.finish(ticket, current: book.id), isActive, let series else { return }
        if let target, target.id != book.id, let index = series.members.books.firstIndex(where: { $0.id == target.id }) {
            move(target, from: index, intoDirectory: false)
            series.onSelect(target)
        } else {
            move(book, from: series.index, intoDirectory: false)
        }
    }

    private func stack(depth: CGFloat, hideFront: Bool) -> some View {
        let size = layout.expandedCoverSize
        let radius = min(15, size.width * 0.055)
        let front = preview.front(current: book, visible: editions?.books ?? [])
        return ZStack {
            if let editions, depth > 0 {
                ForEach(Array(editions.backCovers(behind: front).enumerated()), id: \.element.id) { index, back in
                    let side: CGFloat = index == 0 ? 1 : -1
                    BookCoverThumbnail(book: back, width: size.width, height: size.height, cornerRadius: radius,
                                       showsFitBackground: false)
                        .scaleEffect(0.94)
                        .rotationEffect(.degrees(5 * side * depth))
                        .offset(x: side * min(12, size.width * 0.06) * depth, y: -5 * depth)
                        .opacity(depth)
                        .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            BookCoverThumbnail(heroBook: front, size: size, perspectivePreview: !reduceMotion)
                .id(front.id)
                .transition(.opacity)
                .opacity(hideFront ? 0 : 1)
                .animation(nil, value: hideFront)
                .rotation3DEffect(.degrees(-5 * depth), axis: (0, 1, 0), perspective: 0.4)
                .shadow(color: .black.opacity(0.2), radius: 12, y: 7)
                .allowsHitTesting(!layout.isCompact)
        }
        .frame(width: size.width, height: size.height)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: front.id)
    }
}

private extension BookCoverThumbnail {
    // The moving and settled covers must start with the same artwork, even
    // when only the directory thumbnail is ready for the first selection.
    init(heroBook book: LibraryBook, size: CGSize, perspectivePreview: Bool = false) {
        self.init(book: book, width: size.width, height: size.height, cornerRadius: min(15, size.width * 0.055),
                  fitsEntireImage: true, showsFitBackground: false, perspectivePreview: perspectivePreview,
                  reservesCanvas: false, allowsCachedPreview: true)
    }
}

private struct SeriesCoverFlight: Identifiable {
    let id = UUID()
    let book: LibraryBook
    let origin: SeriesDirectoryGrid.Origin
    let intoDirectory: Bool
}

/// Only this layer travels. Keep the high resolution request throughout the
/// movement, including a reversal if the pointer exits during the entrance.
private struct MovingSeriesCover: View {
    let flight: SeriesCoverFlight
    let layout: BookDetailHeroMotionMetrics.Layout
    let grid: SeriesDirectoryGrid
    let completed: () -> Void
    @State private var atRow: Bool

    init(flight: SeriesCoverFlight, layout: BookDetailHeroMotionMetrics.Layout,
         grid: SeriesDirectoryGrid, completed: @escaping () -> Void) {
        self.flight = flight
        self.layout = layout
        self.grid = grid
        self.completed = completed
        // Seed the insertion endpoint once. A reversal retains the interpolated position.
        _atRow = State(initialValue: !flight.intoDirectory)
    }

    var body: some View {
        let size = layout.expandedCoverSize
        let anchor = source
        let scale = atRow ? anchor.scale : layout.coverFrame.width / size.width
        BookCoverThumbnail(heroBook: flight.book, size: size)
            .rotation3DEffect(.degrees(atRow ? 0 : -5 * layout.secondaryOpacity), axis: (0, 1, 0), perspective: 0.4)
            .scaleEffect(scale)
            .shadow(color: .black.opacity(atRow ? 0.08 : 0.2), radius: atRow ? 2 : 12, y: atRow ? 1 : 7)
            .offset(atRow ? anchor.offset : .zero)
            .opacity(atRow && anchor.offscreen ? 0 : 1)
            .onChange(of: flight.id, initial: true) {
                withAnimation(.smooth(duration: 0.31), completionCriteria: .removed) {
                    atRow = flight.intoDirectory
                } completion: {
                    completed()
                }
            }
    }

    private var source: (offset: CGSize, scale: CGFloat, offscreen: Bool) {
        switch flight.origin {
        case .row(let row):
            let x = 8 + grid.thumbnailWidth / 2 - layout.coverColumnWidth / 2
            let y = grid.bar + (row + 0.5) * grid.stride - grid.height / 2
            return (CGSize(width: x, height: y), grid.thumbnailHeight / layout.expandedCoverSize.height, false)
        case .above, .below:
            return (CGSize(width: 0, height: flight.origin == .above ? -42 : 42), 0.84, true)
        }
    }
}
