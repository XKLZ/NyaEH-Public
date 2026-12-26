import SwiftUI

/// A locate request is a sparse batch. Later ordinary requests fill the first gaps
/// without extracting pages already available in this visit.
enum BookDetailPreviewPlan {
    static func indices(total: Int, loaded: Set<Int>, target: Int?, limit: Int) -> [Int] {
        guard total > 0 else { return [] }
        let requested = limit > 0 ? min(total, limit) : total
        if let target {
            let count = min(requested, 24)
            let index = min(total - 1, max(target, 0))
            guard !loaded.contains(index) else { return [] }
            let first = min(total - count, max(0, index - count / 2))
            return (first..<(first + count)).filter { !loaded.contains($0) }
        }
        return Array((0..<total).lazy.filter { !loaded.contains($0) }.prefix(requested))
    }
}

/// The visit remembers its sparse grid and a bounded set of downsampled pages.
/// An archive is owned only by the mounted section after an explicit load.
@MainActor @Observable
final class BookDetailPreviewMemory {
    private(set) var id: LibraryBook.ID?
    private var path: String?
    private var modified: Int64?
    private(set) var indices: [Int] = []
    private(set) var total: Int?
    private(set) var cache: [Int: BookReaderLoadedPage] = [:]
    private(set) var failed: Set<Int> = []

    func matches(_ book: LibraryBook) -> Bool {
        id == book.id && path == book.filepath && modified == book.mtime
    }

    func prepare(_ book: LibraryBook, total: Int, target: Int?, limit: Int, retry: Bool) {
        if !matches(book) || self.total != total { clear() }
        id = book.id
        path = book.filepath
        modified = book.mtime
        self.total = total
        if !retry || indices.isEmpty {
            let loaded = Set(indices)
            let next = BookDetailPreviewPlan.indices(total: total, loaded: loaded, target: target, limit: limit)
            indices = loaded.union(next).sorted()
        }
        failed.removeAll()
    }

    func save(_ thumbnail: ReaderDecodedThumbnail, visible: Set<Int>) {
        guard thumbnail.image != nil else {
            failed.insert(thumbnail.index)
            return
        }
        cache[thumbnail.index] = BookReaderLoadedPage(thumbnail: thumbnail)
        let evicted = ReaderThumbnailCachePolicy.evictedIndices(
            costs: cache.mapValues(\.decodedCost), center: thumbnail.index, visibleIndices: visible
        )
        for index in evicted { cache[index] = nil }
    }

    func clear() {
        id = nil
        path = nil
        modified = nil
        indices = []
        cache = [:]
        failed = []
        total = nil
    }
}

struct BookDetailPreviewSection: View {
    let book: LibraryBook
    let isActive: Bool
    let memory: BookDetailPreviewMemory
    let readingState: BookReadingState?
    let initialLoadLimit: Int
    let hoverPreviewDelayMilliseconds: Int
    let localizer: AppLocalizer
    let resolveLibraryRootURL: @MainActor () throws -> URL?
    let onOpenReader: (Int) -> Void
    let onLocate: (Int) -> Void

    @State private var session: ReaderArchiveSession?
    @State private var visible: Set<Int> = []
    private var pages: [Int] { memory.matches(book) ? memory.indices : [] }
    private var totalPageCount: Int? { memory.matches(book) ? memory.total : nil }
    @State private var errorMessage: String?
    @State private var failedTarget: Int?
    @State private var hoverPreviewPresenter = BookReaderHoverPreviewPresenter()
    @State private var hoverPreviewTask: Task<Void, Never>?
    @State private var loadTask: Task<Void, Never>?
    @State private var loadLifecycle = BookReaderLoadLifecycleState()
    @State private var sectionSize: CGSize = .zero
    @State private var hostWindow: NSWindow?
    @Environment(\.nyaehAccentColor) private var accent

    private var currentIndex: Int? {
        guard let index = readingState?.currentPageIndex else { return nil }
        return min(max(0, index), max(0, (totalPageCount ?? Int.max) - 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(localizer.string(.detailPreview), systemImage: "book.pages").font(.headline)
                Spacer()
                if loadLifecycle.isLoading { ProgressView().controlSize(.small) }
                if let index = currentIndex {
                    Button(localizer.string(.detailLocatePage), systemImage: "scope") { load(target: index) }
                        .accessibilityIdentifier("detail.preview.locate")
                        .disabled(loadLifecycle.isLoading)
                }
            }
            if let errorMessage = errorMessage ?? (memory.failed.isEmpty ? nil : localizer.string(.detailPreviewPartial)) {
                HStack {
                    Label(errorMessage, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                    Spacer()
                    Button(localizer.string(.characterTopicRetry)) { load(target: failedTarget, retry: !memory.failed.isEmpty) }
                        .accessibilityIdentifier("detail.preview.retry")
                }
            } else if pages.isEmpty && !loadLifecycle.isLoading {
                Button {
                    load()
                } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "rectangle.grid.3x2").font(.title).foregroundStyle(.secondary)
                        Text(localizer.string(.readerLoad))
                    }
                    .frame(maxWidth: .infinity, minHeight: 92)
                    .background(.secondary.opacity(0.07), in: .rect(cornerRadius: 10))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("detail.preview.load")
            }
            if !pages.isEmpty {
                grid
                HStack {
                    if let totalPageCount, pages.count < totalPageCount {
                        Button(localizer.string(.readerLoadMore), systemImage: "plus") { load() }
                            .disabled(loadLifecycle.isLoading)
                            .accessibilityIdentifier("detail.preview.more")
                    }
                    Spacer()
                    Text("\(localizer.string(.readerLoadedPages))  \(pages.count) / \(totalPageCount ?? pages.count)")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: .rect(cornerRadius: 14))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            sectionSize = size
            hideHoverPreview()
        }
        .background(BookReaderHostWindowReader { hostWindow = $0 })
        .onChange(of: isActive) { if !isActive { cancelRequests() } }
        .onChange(of: book.filepath) { clear() }
        .onChange(of: book.mtime) { clear() }
        .onDisappear { cancelRequests() }
    }

    private var grid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 118, maximum: 164), spacing: 12)],
                  alignment: .leading, spacing: 12) {
            ForEach(pages, id: \.self) { index in
                GeometryReader { proxy in
                    if let page = memory.cache[index] {
                        tile(page, proxy: proxy)
                    } else if session == nil || memory.failed.contains(index) {
                        Button {
                            load(target: index)
                        } label: {
                            Label("\(index + 1)", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        .help(localizer.string(.readerLoad))
                        .disabled(loadLifecycle.isLoading)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(height: 238)
                .id(BookDetailAnchor.page(index))
                .onAppear { visible.insert(index) }
                .onDisappear { visible.remove(index) }
                .task(id: session.map(ObjectIdentifier.init)) {
                    guard let source = session, memory.cache[index] == nil, !Task.isCancelled else { return }
                    let batch = await source.loadThumbnails(indices: [index], maximumPixelSize: 512)
                    guard !Task.isCancelled, session === source, memory.matches(book),
                          let thumb = batch.thumbnails.first else { return }
                    memory.save(thumb, visible: visible)
                }
            }
        }
    }

    private func tile(_ page: BookReaderLoadedPage, proxy: GeometryProxy) -> some View {
        let selected = page.index == currentIndex
        return Button {
            hideHoverPreview()
            onOpenReader(page.id)
        } label: {
            BookReaderPageTile(page: page, localizer: localizer)
                .padding(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(accent.opacity(selected ? 0.11 : 0), in: .rect(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? accent : .clear, lineWidth: 2)
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("detail.preview.page.\(page.index + 1)")
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                scheduleHoverPreview(for: page, tileFrame: proxy.frame(in: .global), location: location)
            case .ended: hideHoverPreview()
            }
        }
    }

    private func load(target: Int? = nil, retry: Bool = false) {
        guard isActive, loadTask == nil else { return }
        if !retry, let target, memory.matches(book), memory.cache[target] != nil {
            onLocate(target)
            return
        }
        guard loadLifecycle.start(bookID: book.id) else { return }
        let expectedID = book.id
        let existing = retry || !memory.failed.isEmpty ? nil : session
        let path = book.filepath
        let limit = initialLoadLimit
        errorMessage = nil
        hideHoverPreview()
        loadTask = Task { @MainActor in
            defer {
                if !Task.isCancelled {
                    loadLifecycle.finish(bookID: expectedID)
                    loadTask = nil
                }
            }
            do {
                try Task.checkCancellation()
                let source: ReaderArchiveSession
                if let existing {
                    source = existing
                } else {
                    guard let root = try resolveLibraryRootURL() else { throw NyaEHError.libraryFolderPermissionRequired }
                    source = try await Task.detached(priority: .userInitiated) {
                        try BookDetailArchive.open(path, root: root)
                    }.cancellableValue
                }
                let total = await source.pageCount()
                guard loadLifecycle.acceptsResult(bookID: expectedID, isCancelled: Task.isCancelled) else { return }
                memory.prepare(book, total: total, target: target, limit: limit, retry: retry)
                session = source
                failedTarget = nil
                if let target, total > 0 { onLocate(min(target, total - 1)) }
            } catch {
                guard loadLifecycle.acceptsResult(bookID: expectedID, isCancelled: Task.isCancelled) else { return }
                failedTarget = target
                errorMessage = BookDetailArchive.message(for: error, localizer: localizer)
            }
        }
    }

    private func cancelRequests() {
        hideHoverPreview()
        loadTask?.cancel()
        loadTask = nil
        loadLifecycle.reset()
        session = nil
        visible = []
    }

    private func clear() {
        cancelRequests()
        memory.clear()
        errorMessage = nil
    }

    private func scheduleHoverPreview(
        for page: BookReaderLoadedPage,
        tileFrame: CGRect,
        location: CGPoint
    ) {
        guard isActive else { return }
        hoverPreviewTask?.cancel()
        let delay = hoverPreviewDelayMilliseconds
        hoverPreviewTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000)
            guard !Task.isCancelled else {
                return
            }

            let pointer = CGPoint(x: tileFrame.minX + location.x, y: tileFrame.minY + location.y)
            let size = hoverPreviewSize(for: page)
            hoverPreviewPresenter.show(
                page: page,
                size: size,
                pointerInWindow: pointer,
                tileFrameInWindow: tileFrame,
                hostWindow: hostWindow
            )
        }
    }

    private func hideHoverPreview() {
        hoverPreviewTask?.cancel()
        hoverPreviewTask = nil
        hoverPreviewPresenter.hide()
    }

    private func hoverPreviewSize(for page: BookReaderLoadedPage) -> CGSize {
        let imageSize = page.image?.size ?? CGSize(width: 420, height: 600)
        return BookReaderHoverPreviewSizer.previewSize(
            imageSize: imageSize,
            availableSize: CGSize(
                width: NSScreen.main?.visibleFrame.width ?? sectionSize.width,
                height: NSScreen.main?.visibleFrame.height ?? sectionSize.height
            ),
            visibleScreenHeight: NSScreen.main?.visibleFrame.height ?? 900
        )
    }

}

struct BookReaderLoadLifecycleState: Equatable {
    private(set) var activeBookID: LibraryBook.ID?

    var isLoading: Bool {
        activeBookID != nil
    }

    mutating func start(bookID: LibraryBook.ID) -> Bool {
        guard activeBookID == nil else {
            return false
        }
        activeBookID = bookID
        return true
    }

    func acceptsResult(bookID: LibraryBook.ID, isCancelled: Bool) -> Bool {
        !isCancelled && activeBookID == bookID
    }

    mutating func finish(bookID: LibraryBook.ID) {
        if activeBookID == bookID {
            activeBookID = nil
        }
    }

    mutating func reset() {
        activeBookID = nil
    }
}

struct BookReaderLoadedPage: Identifiable {
    var index: Int
    var path: String
    var image: NSImage?
    var decodedCost: Int

    var id: Int {
        index
    }

    var displayName: String {
        URL(fileURLWithPath: path).lastPathComponent
    }

    init(thumbnail: ReaderDecodedThumbnail) {
        index = thumbnail.index
        path = thumbnail.path
        image = thumbnail.image
        decodedCost = thumbnail.decodedCost
    }

    init(decodedPage: ReaderDecodedPage) {
        index = decodedPage.index
        path = decodedPage.path
        image = decodedPage.image
        decodedCost = decodedPage.decodedCost
    }

}

private struct BookReaderPageTile: View {
    let page: BookReaderLoadedPage
    let localizer: AppLocalizer

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.secondary.opacity(0.08))

                if let image = page.image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                } else {
                    Image(systemName: "photo")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .aspectRatio(0.72, contentMode: .fit)
            .overlay(alignment: .topLeading) {
                Text("\(page.index + 1)")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(.regularMaterial, in: Capsule())
                    .padding(6)
            }

            Text(page.displayName)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .accessibilityLabel("\(localizer.string(.readerOpen)) \(page.index + 1)")
    }
}

enum BookReaderHoverPreviewSizer {
    static func previewSize(
        imageSize: CGSize,
        availableSize: CGSize,
        visibleScreenHeight: CGFloat
    ) -> CGSize {
        let margin: CGFloat = 24
        let minimumSize = CGSize(width: 220, height: 260)
        let maxWidth = max(availableSize.width - margin, minimumSize.width)
        let availableHeight = availableSize.height > 0 ? availableSize.height : visibleScreenHeight
        let maxHeight = max(min(availableHeight * 0.85, visibleScreenHeight * 0.85), minimumSize.height)
        let sourceWidth = max(imageSize.width, 1)
        let sourceHeight = max(imageSize.height, 1)
        let scale = min(maxWidth / sourceWidth, maxHeight / sourceHeight)
        return CGSize(
            width: max(sourceWidth * scale, minimumSize.width),
            height: max(sourceHeight * scale, minimumSize.height)
        )
    }
}

private struct BookReaderHoverPreviewView: View {
    let page: BookReaderLoadedPage

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.regularMaterial)

            if let image = page.image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(8)
            } else {
                Image(systemName: "photo")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
            }
        }
        .overlay(alignment: .topLeading) {
            Text("\(page.index + 1)")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.thinMaterial, in: Capsule())
                .padding(8)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.30), radius: 20, x: 0, y: 10)
    }
}

private struct BookReaderHostWindowReader: NSViewRepresentable {
    var onResolve: (NSWindow?) -> Void

    func makeNSView(context: Context) -> WindowReadingView {
        let view = WindowReadingView()
        view.onWindowChange = onResolve
        return view
    }

    func updateNSView(_ nsView: WindowReadingView, context: Context) {
        nsView.onWindowChange = onResolve
        DispatchQueue.main.async {
            onResolve(nsView.window)
        }
    }

    final class WindowReadingView: NSView {
        var onWindowChange: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindowChange?(window)
        }
    }
}

@MainActor
private final class BookReaderHoverPreviewPresenter {
    private var panel: NSPanel?

    func show(
        page: BookReaderLoadedPage,
        size: CGSize,
        pointerInWindow: CGPoint,
        tileFrameInWindow: CGRect,
        hostWindow: NSWindow?
    ) {
        guard let hostWindow,
              let contentView = hostWindow.contentView,
              let screen = hostWindow.screen ?? NSScreen.main else {
            return
        }

        let contentHeight = contentView.bounds.height
        let pointerInScreen = CGPoint(
            x: hostWindow.frame.minX + pointerInWindow.x,
            y: hostWindow.frame.minY + contentHeight - pointerInWindow.y
        )
        let tileFrameInScreen = CGRect(
            x: hostWindow.frame.minX + tileFrameInWindow.minX,
            y: hostWindow.frame.minY + contentHeight - tileFrameInWindow.maxY,
            width: tileFrameInWindow.width,
            height: tileFrameInWindow.height
        )
        let origin = BookReaderHoverPreviewPlacement.origin(
            previewSize: size,
            pointerInScreen: pointerInScreen,
            tileFrameInScreen: tileFrameInScreen,
            visibleFrame: screen.visibleFrame
        )
        let hostingController = NSHostingController(rootView: BookReaderHoverPreviewView(page: page))

        let panel = panel ?? makePanel()
        panel.contentViewController = hostingController
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFrontRegardless()
        self.panel = panel
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.transient, .ignoresCycle]
        return panel
    }
}

enum BookReaderHoverPreviewPlacement {
    static func origin(
        previewSize: CGSize,
        pointerInScreen: CGPoint,
        tileFrameInScreen: CGRect,
        visibleFrame: CGRect
    ) -> CGPoint {
        let margin: CGFloat = 12
        let gap: CGFloat = 24
        let preferredX = tileFrameInScreen.maxX + gap
        let fallbackX = tileFrameInScreen.minX - gap - previewSize.width
        let rawX = preferredX + previewSize.width + margin <= visibleFrame.maxX
            ? preferredX
            : fallbackX
        let minX = visibleFrame.minX + margin
        let maxX = visibleFrame.maxX - previewSize.width - margin
        let minY = visibleFrame.minY + margin
        let maxY = visibleFrame.maxY - previewSize.height - margin
        return CGPoint(
            x: min(max(rawX, minX), maxX),
            y: min(max(pointerInScreen.y - previewSize.height / 2, minY), maxY)
        )
    }
}
