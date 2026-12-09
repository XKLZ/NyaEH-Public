import AppKit
@testable import NyaEHCore

@MainActor
extension SearchToolbarProbe {
    func checkToolbarResize() async throws {
        setAppearance(.light, false)
        try await resize(1280)
        guard let root = window.contentView,
              let sidebar = input.views(root).compactMap({ $0 as? NSTableView }).first(where: { $0.numberOfRows >= 3 })
        else { throw TestRuntime.failure("Missing sidebar for the resize probe") }

        func visit(_ row: Int) {
            sidebar.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        func visible(_ id: String) -> Bool {
            window.toolbar?.visibleItems?.contains { $0.itemIdentifier.rawValue == id } == true
        }
        let checksNativeGlass = Bundle.main.object(forInfoDictionaryKey: "NyaEHCheckNativeToolbarGlass") as? Bool == true
        func checkGlass(_ page: LibraryDestination, settled: Bool = true) throws {
            guard checksNativeGlass else { return }
            let layout = RootToolbarLayout(page, expanded: visible("search-layout-card"))
            try checkNativeGlass(layout, settled: settled)
        }
        func waitForGlass(_ page: LibraryDestination, control: String) async throws {
            for _ in 0..<100 {
                if visible(control), (try? checkGlass(page)) != nil { return }
                try await Task.sleep(for: .milliseconds(16))
            }
            try require(visible(control), "Toolbar did not reach its destination")
            try checkGlass(page)
        }

        // Keep the left edge stationary. Drive the actual QA window one width at a
        // time while ScreenCaptureKit independently records what AppKit presents.
        func sweep(to end: CGFloat, checking page: LibraryDestination? = nil) async throws {
            let start = window.frame.width
            let steps = max(1, Int(ceil(abs(end - start) / 24)))
            for step in 1...steps {
                var frame = window.frame
                frame.size.width = start + (end - start) * CGFloat(step) / CGFloat(steps)
                window.setFrame(frame, display: true)
                try await Task.sleep(for: .milliseconds(18))
                if let page { try checkGlass(page, settled: page == .home) }
            }
        }
        func record(_ name: String, page: LibraryDestination, widths: [CGFloat]) async throws {
            let movie = try WindowFrames(folder: folder.appending(path: name), topStripHeight: 64)
            try checkGlass(page)
            try await movie.start(window, framesPerSecond: 60)
            try await Task.sleep(for: .milliseconds(120))
            for width in widths { try await sweep(to: width, checking: page) }
            try await Task.sleep(for: .milliseconds(130))
            try await movie.stop()
            try checkGlass(page)
        }

        visit(1)
        try await Task.sleep(for: .milliseconds(480))
        try require(visible("home-shuffle") && visible("root-task-center"), "Missing home controls")
        if checksNativeGlass { try await captureToolbarFeedback(home: true) }
        try await record("home", page: .home, widths: [760, 1100, 900, 1280])

        visit(0)
        try await Task.sleep(for: .milliseconds(480))
        if !preferences.isAdvancedSearchHeaderPinned { try await togglePin() }
        try await Task.sleep(for: .milliseconds(500))
        try require(visible("search-layout-card"), "Missing expanded search layout")
        if checksNativeGlass { try await captureToolbarFeedback(home: false) }
        try await record("search", page: .search, widths: [400, 780, 624, 1280])
        try await resize(900)
        try checkGlass(.search)
        try await select(localizer.string(.advancedSearchRows), from: control("search-layout-menu"))
        try require(catalog.advancedSearchResultLayout == .row, "Compact menu did not change the layout")
        for width in [620, 540, 460, 400, 320] {
            try await resize(CGFloat(width))
            if !visible("search-layout-menu"), overflowButton() != nil { break }
        }
        guard !visible("search-layout-menu"), let overflow = overflowButton() else {
            throw TestRuntime.failure("Layout did not enter the native overflow")
        }
        try await select(localizer.string(.advancedSearchCards), from: overflow)
        try require(catalog.advancedSearchResultLayout == .card, "Overflow did not change the layout")
        try await resize(1280)

        let switching = try WindowFrames(folder: folder.appending(path: "navigation"), topStripHeight: 64)
        try await switching.start(window, framesPerSecond: 60)
        try await Task.sleep(for: .milliseconds(120))
        let firstChange = ProcessInfo.processInfo.systemUptime
        visit(1)
        try await waitForGlass(.home, control: "home-shuffle")
        try await Task.sleep(for: .milliseconds(500))
        let returnChange = ProcessInfo.processInfo.systemUptime
        visit(0)
        try await waitForGlass(.search, control: "search-mode-broad")
        try await Task.sleep(for: .milliseconds(500))
        // A short sleep can fall entirely inside target layout preparation.
        // Reverse and resize only after the recorder sees symbols in flight.
        guard let modeItem = window.toolbar?.visibleItems?.first(where: { $0.itemIdentifier.rawValue == "search-mode-broad" })?.view,
              let taskItem = window.toolbar?.visibleItems?.first(where: { $0.itemIdentifier.rawValue == "root-task-center" })?.view else {
            throw TestRuntime.failure("Missing wide toolbar landmarks")
        }
        let modeFrame = modeItem.convert(modeItem.bounds, to: nil)
        let rightX = Int(taskItem.convert(taskItem.bounds, to: nil).midX)
        let leftX = Int(modeFrame.minX)
        let glyphBand = CGRect(x: leftX, y: Int(window.frame.height - modeFrame.midY) - 9, width: rightX - leftX, height: 19)
        func nextGlyph(after start: TimeInterval, where matches: (Int) -> Bool) async throws -> Int {
            let directory = folder.appending(path: "navigation")
            var previous: URL?
            for _ in 0..<120 {
                let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
                    .filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
                if let frame = files.dropLast().last, frame != previous,
                   let time = Double(frame.deletingPathExtension().lastPathComponent.split(separator: "-").last ?? ""), time >= start,
                   let image = NSImage(contentsOf: frame)?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                   let band = image.cropping(to: glyphBand),
                   let context = CGContext(data: nil, width: band.width, height: band.height, bitsPerComponent: 8,
                                           bytesPerRow: band.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
                   let data = context.data?.assumingMemoryBound(to: UInt8.self) {
                    previous = frame
                    context.draw(band, in: CGRect(x: 0, y: 0, width: band.width, height: band.height))
                    if let first = (0..<band.width).first(where: { x in
                        (0..<band.height).filter { data[$0 * context.bytesPerRow + x] < 135 }.count >= 3
                    }), matches(leftX + first) { return leftX + first }
                }
                try await Task.sleep(for: .milliseconds(9))
            }
            throw TestRuntime.failure("Toolbar did not cross the requested on-screen landmark")
        }
        let rapidChanges = ProcessInfo.processInfo.systemUptime
        visit(1)
        let foldingX = try await nextGlyph(after: rapidChanges) { $0 > leftX + 44 && $0 < rightX - 60 }
        let reversal = ProcessInfo.processInfo.systemUptime
        visit(0)
        _ = try await nextGlyph(after: reversal) { $0 < foldingX - 18 }
        visit(1)
        try await waitForGlass(.home, control: "home-shuffle")
        let growing = ProcessInfo.processInfo.systemUptime
        visit(0)
        _ = try await nextGlyph(after: growing) { $0 > leftX + 45 && $0 < rightX - 75 }
        let resizeStart = ProcessInfo.processInfo.systemUptime
        try await sweep(to: 880)
        try await Task.sleep(for: .milliseconds(300))
        try await switching.stop()
        let timings = ["searchToHome": firstChange, "homeToSearch": returnChange, "rapid": rapidChanges, "reversal": reversal, "resize": resizeStart]
        try JSONEncoder().encode(timings).write(to: folder.appending(path: "navigation/times.json"))
        try require(visible("search-layout-menu") && visible("root-task-center"), "Missing active controls after interruption")
        try await resize(1280)

        setAppearance(.dark, true)
        try await Task.sleep(for: .milliseconds(180))
        visit(1)
        try await waitForGlass(.home, control: "home-shuffle")
        visit(0)
        try await waitForGlass(.search, control: "search-mode-broad")
        try await checkModeKeyboard()
        setAppearance(.light, false)
        try await Task.sleep(for: .milliseconds(250))
        catalog.advancedSearchResultLayout = .expandedRow
        func queryField() -> NSSearchField? {
            guard let frameView = window.contentView?.superview else { return nil }
            return input.views(frameView).compactMap { $0 as? NSSearchField }.first {
                $0.delegate is NativeSearchField.Coordinator && $0.window === window && !$0.isHiddenOrHasHiddenAncestor
            }
        }
        let pinned = queryField()
        try await togglePin()
        for _ in 0..<60 where pinned?.window != nil || queryField() == nil { try await Task.sleep(for: .milliseconds(20)) }
        let point = try await settledFirstBookPoint()
        guard let field = queryField(), field !== pinned, let scroll = input.hitScrollViews(at: point).first else {
            throw TestRuntime.failure("Missing unpinned query or scrollable search results")
        }
        let clip = scroll.contentView
        var target = clip.bounds
        target.origin.y = -100_000
        target.origin.y = clip.constrainBoundsRect(target).minY + 240
        clip.scroll(to: clip.constrainBoundsRect(target).origin)
        scroll.reflectScrolledClipView(clip)
        try await Task.sleep(for: .milliseconds(240))
        let fieldFrame = field.convert(field.bounds, to: nil)
        guard let task = window.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "root-task-center" })?.view else {
            throw TestRuntime.failure("Missing task center")
        }
        try require(abs(fieldFrame.midY - task.convert(task.bounds, to: nil).midY) < 6, "Query did not dock: field=\(fieldFrame), task=\(task.convert(task.bounds, to: nil)), scroll=\(clip.bounds), class=\(type(of: field))")
        input.click(at: NSPoint(x: fieldFrame.midX, y: fieldFrame.midY))
        guard let editor = field.currentEditor() as? NSTextView else { throw TestRuntime.failure("Docked query did not focus") }
        let submitted = catalog.submittedSearchText
        editor.setMarkedText("搜", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        try await sweep(to: 780)
        try await sweep(to: 1280)
        try require(window.firstResponder === editor && editor.hasMarkedText() && editor.string.contains("搜") &&
                    catalog.submittedSearchText == submitted, "Resize disrupted docked query composition")
        editor.insertText("QA", replacementRange: editor.markedRange())
        try await Task.sleep(for: .milliseconds(450))

        let picture = folder.appending(path: "cover.png")
        try await WindowFrames.photograph(window, to: picture)
        catalog.searchByCoverImage(at: picture, localizer: localizer)
        for _ in 0..<60 where !catalog.isCoverImageSearchActive || visible("search-mode-broad") {
            try await Task.sleep(for: .milliseconds(25))
        }
        try require(catalog.isCoverImageSearchActive && visible("search-grouping") && !visible("search-sort-menu") &&
                    !visible("search-sort-direction") && !visible("search-mode-broad"), "Incorrect image-search controls")
    }
}
